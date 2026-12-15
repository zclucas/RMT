#ifndef SHMVAR_EXPORTS
#define SHMVAR_EXPORTS
#endif

#include "shm_core.hpp"
#ifndef _WIN32
#include <sys/mman.h>
#include <unistd.h>
#endif

namespace shm {

// Global in-process context & lifecycle lock definitions
ShmContext g_ctx;
std::mutex g_lifecycleLock;

// Find existing node or bucket insertion point
ShmNode* FindNode(uint8_t* base, ShmHeader* header, std::string_view key, uint32_t keyHash, uint32_t* outPrevOffset, uint32_t* outBucketIdx, uint32_t* outNodeOffset) noexcept {
    uint32_t bucket = keyHash % shm::HASH_BUCKET_COUNT;
    if (outBucketIdx) *outBucketIdx = bucket;

    uint32_t prev = shm::OFFSET_NIL;
    uint32_t curr = header->buckets[bucket];

    while (curr != shm::OFFSET_NIL) {
        auto* node = OffsetToPointer<shm::ShmNode>(base, curr);
        if (!node) break;
        if (node->keyLen == key.size()) {
            const char* keyPtr = OffsetToPointer<const char>(base, node->keyOffset);
            if (keyPtr && key == std::string_view(keyPtr, node->keyLen)) {
                if (outPrevOffset) *outPrevOffset = prev;
                if (outNodeOffset) *outNodeOffset = curr;
                return node;
            }
        }
        prev = curr;
        curr = node->nextOffset;
    }

    if (outPrevOffset) *outPrevOffset = prev;
    if (outNodeOffset) *outNodeOffset = shm::OFFSET_NIL;
    return nullptr;
}

// Find or allocate a new ShmNode and key buffer via Buddy Allocator
ShmNode* GetOrCreateNode(ShmHeader& header, uint8_t* base, std::string_view key, uint32_t keyHash) noexcept {
    uint32_t prevOffset = shm::OFFSET_NIL;
    uint32_t bucketIdx = 0;
    auto* node = FindNode(base, &header, key, keyHash, &prevOffset, &bucketIdx);
    if (node) {
        return node;
    }

    auto allocator = MakeAllocator(header, base);
    if (!allocator.IsValid()) return nullptr;

    uint32_t nodeOff = allocator.Allocate(sizeof(shm::ShmNode));
    if (nodeOff == shm::OFFSET_NIL) return nullptr;

    uint32_t keyOff = allocator.Allocate(key.size() + 1);
    if (keyOff == shm::OFFSET_NIL) {
        allocator.Free(nodeOff); // Clean rollback on key alloc failure
        return nullptr;
    }

    char* keyDst = OffsetToPointer<char>(base, keyOff);
    std::memcpy(keyDst, key.data(), key.size());
    keyDst[key.size()] = '\0';

    node = OffsetToPointer<shm::ShmNode>(base, nodeOff);
    node->nextOffset = header.buckets[bucketIdx];
    node->type = SHMVAR_TYPE_NONE;
    node->keyLen = static_cast<uint32_t>(key.size());
    node->payload = 0;
    node->keyOffset = keyOff;
    node->reserved = 0;

    header.buckets[bucketIdx] = nodeOff;
    header.entryCount++;

    return node;
}

// Allocate a private copy before publication. The writer mutex serializes
// allocations, but readers may still be using the previous immutable buffer.
int32_t SetBlobValue(CrossProcessExclusiveLock& lock, ShmHeader& header, uint8_t* base,
                     std::string_view key, uint32_t hash, const void* data, size_t size,
                     uint32_t type, bool terminate) noexcept {
    if (size > UINT32_MAX - unsigned(terminate)) return SHMVAR_ERR_NO_MEM;
    const auto len = static_cast<uint32_t>(size + terminate);
    auto allocator = MakeAllocator(header, base);
    auto* node = FindNode(base, &header, key, hash, nullptr, nullptr);
    const bool blob = node && (node->type == SHMVAR_TYPE_STRING || node->type == SHMVAR_TYPE_BYTES);
    const auto old = blob ? BlobOffset(Payload(node).load()) : OFFSET_NIL;
    auto off = len ? allocator.Allocate(len) : OFFSET_NIL;
    if (len && off == OFFSET_NIL) {
        // Near capacity, reuse only after all previous readers have gone.
        if (old == OFFSET_NIL || allocator.GetAllocSize(old) < len) return SHMVAR_ERR_NO_MEM;
        lock.drain();
        off = old;
    }
    if (size) std::memcpy(base + off, data, size);
    if (terminate) base[off + size] = 0;
    if (!node || node->type != type) {
        lock.drain();
        if (!node) node = GetOrCreateNode(header, base, key, hash);
        if (!node) {
            allocator.Free(off);
            return SHMVAR_ERR_NO_MEM;
        }
        node->type = type;
    }
    Payload(node).exchange((uint64_t(len) << 32) | off);
    if (old != OFFSET_NIL && old != off) {
        lock.drain();
        allocator.Free(old);
    }
    return SHMVAR_OK;
}

// Internal close without lock
void CloseInternal() noexcept {
#ifdef _WIN32
    if (g_ctx.baseAddr) {
        const DWORD rc = WaitForSingleObject(g_ctx.sync.hWriterMutex, 5000);
        if (rc == WAIT_OBJECT_0 || rc == WAIT_ABANDONED) {
            if (g_ctx.sync.participant) g_ctx.sync.participant->pid = 0;
            ReleaseMutex(g_ctx.sync.hWriterMutex);
        }
        g_ctx.sync.participant = nullptr;
        UnmapViewOfFile(g_ctx.baseAddr);
        g_ctx.baseAddr = nullptr;
    }
    if (g_ctx.hMapFile) {
        CloseHandle(g_ctx.hMapFile);
        g_ctx.hMapFile = nullptr;
    }
    if (g_ctx.sync.hWriterMutex) {
        CloseHandle(g_ctx.sync.hWriterMutex);
        g_ctx.sync.hWriterMutex = nullptr;
    }
    if (g_ctx.sync.hNotifyEvent) {
        CloseHandle(g_ctx.sync.hNotifyEvent);
        g_ctx.sync.hNotifyEvent = nullptr;
    }
#else
    if (g_ctx.baseAddr) {
        munmap(g_ctx.baseAddr, g_ctx.mappedSize);
        g_ctx.baseAddr = nullptr;
    }
    if (g_ctx.shmFd >= 0) {
        close(g_ctx.shmFd);
        g_ctx.shmFd = -1;
    }
#endif
    g_ctx.mappedSize = 0;
    g_ctx.mapName.clear();
    g_ctx.isCreator = false;
}

} // namespace shm
