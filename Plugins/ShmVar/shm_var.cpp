#ifndef SHMVAR_EXPORTS
#define SHMVAR_EXPORTS
#endif

#include "shm_var.h"
#include "shm_core.hpp"
#ifndef _WIN32
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#endif

using namespace shm;

extern "C" {

SHMVAR_API int32_t ShmVar_Init(const char* mapName, size_t initialSize) {
    if (!mapName || *mapName == '\0') {
        return SHMVAR_ERR_INVALID_ARG;
    }

    std::lock_guard<std::mutex> guard(g_lifecycleLock);

    // If already initialized with same name, return OK
    if (g_ctx.baseAddr != nullptr && g_ctx.mapName == mapName) {
        return SHMVAR_OK;
    }

    // If already attached to a different map, safely close old resources first
    if (g_ctx.baseAddr != nullptr) {
        CloseInternal();
    }

    // Default 16MB if 0 or too small
    if (initialSize < 1024 * 1024) {
        initialSize = 16 * 1024 * 1024;
    }

#ifdef _WIN32
    std::string shmName = std::string("Local\\ShmVar_Map_") + mapName;
    std::string mtxName = std::string("Local\\ShmVar_Mtx_") + mapName;
    std::string nrEvtName = std::string("Local\\ShmVar_NREvt_") + mapName;
    std::string ntfEvtName = std::string("Local\\ShmVar_Evt_") + mapName;

    // Create / Open Writer Mutex
    HANDLE hWriterMutex = CreateMutexA(NULL, FALSE, mtxName.c_str());
    if (!hWriterMutex) {
        return SHMVAR_ERR_SYS_FAIL;
    }

    // Create / Open NoReaders Event (Manual-reset, initially signaled when created)
    HANDLE hNoReadersEvent = CreateEventA(NULL, TRUE, TRUE, nrEvtName.c_str());
    if (!hNoReadersEvent) {
        CloseHandle(hWriterMutex);
        return SHMVAR_ERR_SYS_FAIL;
    }

    // Create / Open Notify Event (Auto-reset event for change broadcast)
    HANDLE hNotifyEvent = CreateEventA(NULL, FALSE, FALSE, ntfEvtName.c_str());
    if (!hNotifyEvent) {
        CloseHandle(hNoReadersEvent);
        CloseHandle(hWriterMutex);
        return SHMVAR_ERR_SYS_FAIL;
    }

    // Create File Mapping using INVALID_HANDLE_VALUE (pure RAM)
    DWORD sizeHigh = static_cast<DWORD>((static_cast<uint64_t>(initialSize) >> 32) & 0xFFFFFFFF);
    DWORD sizeLow = static_cast<DWORD>(initialSize & 0xFFFFFFFF);

    HANDLE hMap = CreateFileMappingA(
        INVALID_HANDLE_VALUE,
        NULL,
        PAGE_READWRITE,
        sizeHigh,
        sizeLow,
        shmName.c_str()
    );

    if (hMap == NULL) {
        CloseHandle(hNotifyEvent);
        CloseHandle(hNoReadersEvent);
        CloseHandle(hWriterMutex);
        return SHMVAR_ERR_SYS_FAIL;
    }

    bool isCreator = (GetLastError() != ERROR_ALREADY_EXISTS);

    // Map view
    uint8_t* pBase = static_cast<uint8_t*>(MapViewOfFile(hMap, FILE_MAP_ALL_ACCESS, 0, 0, 0));
    if (!pBase) {
        CloseHandle(hMap);
        CloseHandle(hNotifyEvent);
        CloseHandle(hNoReadersEvent);
        CloseHandle(hWriterMutex);
        return SHMVAR_ERR_SYS_FAIL;
    }

    auto* header = reinterpret_cast<shm::ShmHeader*>(pBase);

    if (isCreator) {
        // Layout: Header at offset 0, Buddy Arena right after Header aligned to 64 bytes
        uint32_t arenaOff = static_cast<uint32_t>((sizeof(shm::ShmHeader) + 63) & ~63);
        uint32_t arenaSz = static_cast<uint32_t>(initialSize - arenaOff);

        // Format Buddy Allocator in the arena
        if (!shm::ShmBuddyAllocator::Format(pBase + arenaOff, arenaSz)) {
            UnmapViewOfFile(pBase);
            CloseHandle(hMap);
            CloseHandle(hNotifyEvent);
            CloseHandle(hNoReadersEvent);
            CloseHandle(hWriterMutex);
            return SHMVAR_ERR_SYS_FAIL;
        }

        header->magic = shm::SHM_MAGIC;
        header->totalSize = initialSize;
        header->arenaOffset = arenaOff;
        header->arenaSize = arenaSz;
        header->changeCount = 0;
        header->entryCount = 0;
        header->readerCount.store(0, std::memory_order_relaxed);
        header->writerWaiting.store(0, std::memory_order_relaxed);
        header->reserved = 0;
        for (size_t i = 0; i < shm::HASH_BUCKET_COUNT; ++i) {
            header->buckets[i] = shm::OFFSET_NIL;
        }
        SetEvent(hNoReadersEvent); // Initially no readers
    } else {
        // Validate existing shared memory layout
        if (header->magic != shm::SHM_MAGIC) {
            UnmapViewOfFile(pBase);
            CloseHandle(hMap);
            CloseHandle(hNotifyEvent);
            CloseHandle(hNoReadersEvent);
            CloseHandle(hWriterMutex);
            return SHMVAR_ERR_SYS_FAIL;
        }
    }

    // Save to g_ctx
    g_ctx.hMapFile = hMap;
    g_ctx.baseAddr = pBase;
    g_ctx.mappedSize = initialSize;
    g_ctx.sync.hWriterMutex = hWriterMutex;
    g_ctx.sync.hNoReadersEvent = hNoReadersEvent;
    g_ctx.sync.hNotifyEvent = hNotifyEvent;
    g_ctx.mapName = mapName;
    g_ctx.isCreator = isCreator;

    return SHMVAR_OK;
#else
    // POSIX (macOS / Linux): shm_open requires leading '/' and no other '/'
    std::string posixName = "/";
    for (const char* p = mapName; *p; ++p) {
        posixName.push_back((*p == '/') ? '_' : *p);
    }

    bool isCreator = false;
    int fd = shm_open(posixName.c_str(), O_RDWR | O_CREAT | O_EXCL, 0666);
    if (fd >= 0) {
        isCreator = true;
        if (ftruncate(fd, static_cast<off_t>(initialSize)) != 0) {
            close(fd);
            shm_unlink(posixName.c_str());
            return SHMVAR_ERR_SYS_FAIL;
        }
    } else if (errno == EEXIST) {
        fd = shm_open(posixName.c_str(), O_RDWR, 0666);
        if (fd < 0) {
            return SHMVAR_ERR_SYS_FAIL;
        }
        struct stat st {};
        if (fstat(fd, &st) == 0 && st.st_size > 0) {
            initialSize = static_cast<size_t>(st.st_size);
        }
    } else {
        return SHMVAR_ERR_SYS_FAIL;
    }

    void* mapped = mmap(nullptr, initialSize, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (mapped == MAP_FAILED) {
        close(fd);
        if (isCreator) shm_unlink(posixName.c_str());
        return SHMVAR_ERR_SYS_FAIL;
    }

    uint8_t* pBase = static_cast<uint8_t*>(mapped);
    auto* header = reinterpret_cast<shm::ShmHeader*>(pBase);

    if (isCreator) {
        uint32_t arenaOff = static_cast<uint32_t>((sizeof(shm::ShmHeader) + 63) & ~63);
        uint32_t arenaSz = static_cast<uint32_t>(initialSize - arenaOff);

        if (!shm::ShmBuddyAllocator::Format(pBase + arenaOff, arenaSz)) {
            munmap(pBase, initialSize);
            close(fd);
            shm_unlink(posixName.c_str());
            return SHMVAR_ERR_SYS_FAIL;
        }

        header->magic = shm::SHM_MAGIC;
        header->totalSize = initialSize;
        header->arenaOffset = arenaOff;
        header->arenaSize = arenaSz;
        header->changeCount = 0;
        header->entryCount = 0;
        header->readerCount.store(0, std::memory_order_relaxed);
        header->writerWaiting.store(0, std::memory_order_relaxed);
        header->reserved = 0;
        header->notifySeq.store(0, std::memory_order_relaxed);

        pthread_rwlockattr_t rwAttr;
        pthread_rwlockattr_init(&rwAttr);
        pthread_rwlockattr_setpshared(&rwAttr, PTHREAD_PROCESS_SHARED);
        pthread_rwlock_init(&header->rwlock, &rwAttr);
        pthread_rwlockattr_destroy(&rwAttr);

        pthread_mutexattr_t mtxAttr;
        pthread_mutexattr_init(&mtxAttr);
        pthread_mutexattr_setpshared(&mtxAttr, PTHREAD_PROCESS_SHARED);
        pthread_mutex_init(&header->notifyMutex, &mtxAttr);
        pthread_mutexattr_destroy(&mtxAttr);

        pthread_condattr_t condAttr;
        pthread_condattr_init(&condAttr);
        pthread_condattr_setpshared(&condAttr, PTHREAD_PROCESS_SHARED);
        pthread_cond_init(&header->notifyCond, &condAttr);
        pthread_condattr_destroy(&condAttr);

        for (size_t i = 0; i < shm::HASH_BUCKET_COUNT; ++i) {
            header->buckets[i] = shm::OFFSET_NIL;
        }
    } else {
        if (header->magic != shm::SHM_MAGIC) {
            munmap(pBase, initialSize);
            close(fd);
            return SHMVAR_ERR_SYS_FAIL;
        }
    }

    g_ctx.shmFd = fd;
    g_ctx.baseAddr = pBase;
    g_ctx.mappedSize = initialSize;
    g_ctx.mapName = mapName;
    g_ctx.isCreator = isCreator;

    return SHMVAR_OK;
#endif
}

SHMVAR_API int32_t ShmVar_Close(void) {
    std::lock_guard<std::mutex> guard(g_lifecycleLock);
    CloseInternal();
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_SetInt(const char* key, int64_t val) {
    if (!key) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessExclusiveLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    int32_t rc = SetScalarValue(*header, g_ctx.baseAddr, keyView, keyHash, val);
    if (rc != SHMVAR_OK) return rc;

    NotifyChange(header, g_ctx.sync);
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_GetInt(const char* key, int64_t* outVal) {
    if (!key || !outVal) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessSharedLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    auto* node = FindNode(g_ctx.baseAddr, header, keyView, keyHash, nullptr, nullptr);

    if (!node) return SHMVAR_ERR_NOT_FOUND;
    if (node->type != SHMVAR_TYPE_INT) return SHMVAR_ERR_TYPE_MISMATCH;

    *outVal = node->payload.intVal;
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_SetDouble(const char* key, double val) {
    if (!key) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessExclusiveLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    int32_t rc = SetScalarValue(*header, g_ctx.baseAddr, keyView, keyHash, val);
    if (rc != SHMVAR_OK) return rc;

    NotifyChange(header, g_ctx.sync);
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_GetDouble(const char* key, double* outVal) {
    if (!key || !outVal) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessSharedLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    auto* node = FindNode(g_ctx.baseAddr, header, keyView, keyHash, nullptr, nullptr);

    if (!node) return SHMVAR_ERR_NOT_FOUND;
    if (node->type != SHMVAR_TYPE_DOUBLE) return SHMVAR_ERR_TYPE_MISMATCH;

    *outVal = node->payload.doubleVal;
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_SetStr(const char* key, const char* str) {
    if (!key || !str) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    std::string_view valView(str);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessExclusiveLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    int32_t rc = SetBlobValue(*header, g_ctx.baseAddr, keyView, keyHash, valView.data(), valView.size(), SHMVAR_TYPE_STRING, true);
    if (rc != SHMVAR_OK) return rc;

    NotifyChange(header, g_ctx.sync);
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_GetStr(const char* key, char* buf, size_t bufSize, size_t* outLen) {
    if (!key) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessSharedLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    auto* node = FindNode(g_ctx.baseAddr, header, keyView, keyHash, nullptr, nullptr);

    if (!node) return SHMVAR_ERR_NOT_FOUND;
    if (node->type != SHMVAR_TYPE_STRING) return SHMVAR_ERR_TYPE_MISMATCH;

    const uint32_t dataLen = node->dataLen; // includes null terminator
    if (outLen) {
        *outLen = dataLen;
    }

    if (!buf || bufSize < dataLen) {
        return SHMVAR_ERR_BUF_TOO_SMALL;
    }

    if (dataLen > 0 && node->payload.dataOffset != shm::OFFSET_NIL) {
        const char* src = OffsetToPointer<const char>(g_ctx.baseAddr, node->payload.dataOffset);
        if (src) {
            std::memcpy(buf, src, dataLen);
        }
    }
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_SetBytes(const char* key, const void* data, size_t size) {
    if (!key || (!data && size > 0)) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessExclusiveLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    int32_t rc = SetBlobValue(*header, g_ctx.baseAddr, keyView, keyHash, data, size, SHMVAR_TYPE_BYTES, false);
    if (rc != SHMVAR_OK) return rc;

    NotifyChange(header, g_ctx.sync);
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_GetBytes(const char* key, void* buf, size_t bufSize, size_t* outLen) {
    if (!key) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessSharedLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    auto* node = FindNode(g_ctx.baseAddr, header, keyView, keyHash, nullptr, nullptr);

    if (!node) return SHMVAR_ERR_NOT_FOUND;
    if (node->type != SHMVAR_TYPE_BYTES) return SHMVAR_ERR_TYPE_MISMATCH;

    const uint32_t dataLen = node->dataLen;
    if (outLen) {
        *outLen = dataLen;
    }

    if (!buf || bufSize < dataLen) {
        return SHMVAR_ERR_BUF_TOO_SMALL;
    }

    if (dataLen > 0 && node->payload.dataOffset != shm::OFFSET_NIL) {
        const void* src = OffsetToPointer(g_ctx.baseAddr, node->payload.dataOffset);
        if (src) {
            std::memcpy(buf, src, dataLen);
        }
    }
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_Delete(const char* key) {
    if (!key) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessExclusiveLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    uint32_t prevOffset = shm::OFFSET_NIL;
    uint32_t bucketIdx = 0;
    uint32_t nodeOffset = shm::OFFSET_NIL;
    auto* node = FindNode(g_ctx.baseAddr, header, keyView, keyHash, &prevOffset, &bucketIdx, &nodeOffset);

    if (!node) return SHMVAR_ERR_NOT_FOUND;

    // Unlink node from hash bucket list
    if (prevOffset == shm::OFFSET_NIL) {
        header->buckets[bucketIdx] = node->nextOffset;
    } else {
        auto* prevNode = OffsetToPointer<shm::ShmNode>(g_ctx.baseAddr, prevOffset);
        if (prevNode) {
            prevNode->nextOffset = node->nextOffset;
        }
    }

    if (header->entryCount > 0) {
        header->entryCount--;
    }

    // Free all associated memory blocks back to Buddy Allocator
    auto allocator = MakeAllocator(*header, g_ctx.baseAddr);
    if (allocator.IsValid()) {
        // 1. Free blob data payload if string or bytes
        if ((node->type == SHMVAR_TYPE_STRING || node->type == SHMVAR_TYPE_BYTES) &&
            node->payload.dataOffset != shm::OFFSET_NIL) {
            allocator.Free(node->payload.dataOffset);
        }

        // 2. Free key buffer
        if (node->keyOffset != shm::OFFSET_NIL) {
            allocator.Free(node->keyOffset);
        }

        // 3. Free node struct itself
        if (nodeOffset != shm::OFFSET_NIL) {
            allocator.Free(nodeOffset);
        }
    }

    NotifyChange(header, g_ctx.sync);
    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_WaitForChange(uint32_t timeoutMs) {
#ifdef _WIN32
    HANDLE hEvt = nullptr;
    {
        std::lock_guard<std::mutex> guard(g_lifecycleLock);
        if (!g_ctx.sync.hNotifyEvent) return SHMVAR_ERR_NOT_INIT;
        hEvt = g_ctx.sync.hNotifyEvent;
    }

    DWORD res = WaitForSingleObject(hEvt, timeoutMs);
    if (res == WAIT_OBJECT_0) {
        return SHMVAR_OK;
    } else if (res == WAIT_TIMEOUT) {
        return SHMVAR_TIMEOUT;
    }
    return SHMVAR_ERR_SYS_FAIL;
#else
    shm::ShmHeader* header = nullptr;
    {
        std::lock_guard<std::mutex> guard(g_lifecycleLock);
        if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;
        header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    }

    uint64_t seq = header->notifySeq.load(std::memory_order_acquire);
    pthread_mutex_lock(&header->notifyMutex);
    int rc = 0;
    if (timeoutMs == 0xFFFFFFFFu) {
        while (header->notifySeq.load(std::memory_order_acquire) == seq && rc == 0) {
            rc = pthread_cond_wait(&header->notifyCond, &header->notifyMutex);
        }
    } else {
        struct timespec ts {};
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_sec += static_cast<time_t>(timeoutMs / 1000);
        ts.tv_nsec += static_cast<long>((timeoutMs % 1000) * 1000000L);
        if (ts.tv_nsec >= 1000000000L) {
            ts.tv_sec += 1;
            ts.tv_nsec -= 1000000000L;
        }
        while (header->notifySeq.load(std::memory_order_acquire) == seq && rc == 0) {
            rc = pthread_cond_timedwait(&header->notifyCond, &header->notifyMutex, &ts);
        }
    }
    pthread_mutex_unlock(&header->notifyMutex);

    if (rc == 0) return SHMVAR_OK;
    if (rc == ETIMEDOUT) return SHMVAR_TIMEOUT;
    return SHMVAR_ERR_SYS_FAIL;
#endif
}

SHMVAR_API int32_t ShmVar_GetType(const char* key, int32_t* outType, size_t* outSize) {
    if (!key) return SHMVAR_ERR_INVALID_ARG;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    std::string_view keyView(key);
    uint32_t keyHash = shm::HashKey(keyView);

    auto* header = reinterpret_cast<shm::ShmHeader*>(g_ctx.baseAddr);
    CrossProcessSharedLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    auto* node = FindNode(g_ctx.baseAddr, header, keyView, keyHash, nullptr, nullptr);

    if (!node) return SHMVAR_ERR_NOT_FOUND;

    if (outType) *outType = node->type;
    if (outSize) *outSize = node->dataLen;

    return SHMVAR_OK;
}

SHMVAR_API int32_t ShmVar_GetKeysPtr(const char** outPtr, size_t* outLen) {
    if (!outPtr || !outLen) return SHMVAR_ERR_INVALID_ARG;
    *outPtr = nullptr;
    *outLen = 0;
    if (!g_ctx.baseAddr) return SHMVAR_ERR_NOT_INIT;

    // Static per-process buffer; sized and filled under the same shared lock,
    // guaranteeing an atomic snapshot with no TOCTOU window.
    static std::string s_keysBuf;

    auto* header = reinterpret_cast<ShmHeader*>(g_ctx.baseAddr);
    CrossProcessSharedLock lock(header, g_ctx.sync);
    if (!lock.isLocked()) return SHMVAR_ERR_SYS_FAIL;

    // First pass: measure required bytes under the lock.
    size_t required = 0;
    for (auto offset : header->buckets) {
        while (offset != OFFSET_NIL) {
            auto* node = OffsetToPointer<ShmNode>(g_ctx.baseAddr, offset);
            required += static_cast<size_t>(node->keyLen) + 1;
            offset = node->nextOffset;
        }
    }

    if (required == 0) {
        s_keysBuf.clear();
        *outPtr = nullptr;
        *outLen = 0;
        return SHMVAR_OK;
    }

    // Resize the static buffer and fill — still inside the same lock.
    s_keysBuf.resize(required);
    char* dst = s_keysBuf.data();
    size_t written = 0;
    for (auto offset : header->buckets) {
        while (offset != OFFSET_NIL) {
            auto* node = OffsetToPointer<ShmNode>(g_ctx.baseAddr, offset);
            const auto* key = OffsetToPointer<const char>(g_ctx.baseAddr, node->keyOffset);
            std::memcpy(dst + written, key, node->keyLen);
            written += node->keyLen;
            dst[written++] = '\0';
            offset = node->nextOffset;
        }
    }

    *outPtr = s_keysBuf.data();
    *outLen = required;
    return SHMVAR_OK;
}

} // extern "C"
