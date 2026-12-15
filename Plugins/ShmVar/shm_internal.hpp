#ifndef SHM_INTERNAL_HPP
#define SHM_INTERNAL_HPP

#include <cstdint>
#include <cstddef>
#include <cstring>
#include <span>
#include <string_view>
#include <concepts>
#include <atomic>
#include <bit>
#ifndef _WIN32
#include <pthread.h>
#endif
#include "shm_var.h"

namespace shm {

constexpr uint32_t SHM_MAGIC = 0x324D4853; // 'SHM2' in little endian
constexpr uint32_t HASH_BUCKET_COUNT = 4096; // 4096 hash buckets
constexpr uint32_t OFFSET_NIL = 0xFFFFFFFF;

constexpr uint32_t STRIPES = 64;
static_assert(HASH_BUCKET_COUNT % STRIPES == 0);
static_assert(std::atomic_ref<uint64_t>::is_always_lock_free);
static_assert(std::atomic<uint32_t>::is_always_lock_free);
static_assert(std::atomic<uint64_t>::is_always_lock_free);

#pragma pack(push, 8)

// Header located at base of Shared Memory mapping
struct ShmHeader {
    uint32_t magic;           // SHM_MAGIC
    uint64_t totalSize;       // Total size of mapping in bytes
    uint32_t arenaOffset;     // Relative offset where Buddy Allocator arena begins
    uint32_t arenaSize;       // Size in bytes of Buddy Allocator arena
    uint32_t entryCount;

#ifdef _WIN32
    // One row per attached process so a terminated Worker cannot leak a pin.
    struct Participant {
        uint32_t pid;
        uint64_t created;
        std::atomic<uint32_t> pins[STRIPES];
    };
    uint32_t used;
    std::atomic<uint64_t> closed;
    Participant participants[256];
#else
    pthread_rwlock_t rwlock;
    pthread_mutex_t notifyMutex;
    pthread_cond_t notifyCond;
    std::atomic<uint64_t> notifySeq;
#endif

    uint32_t buckets[HASH_BUCKET_COUNT]; // Offset to head of linked list in each bucket
};

// Node in hash map linked list
struct ShmNode {
    uint32_t nextOffset;      // OFFSET_NIL if end of bucket list
    uint32_t type;            // ShmVarType
    uint32_t keyLen;          // Length of key string (not including '\0')
    uint32_t padding;
    alignas(8) uint64_t payload; // numeric bits or (blob length << 32) | arena offset
    uint32_t keyOffset;       // Offset to key string buffer
    uint32_t reserved;        // 8-byte alignment padding
};

#pragma pack(pop)
#ifdef _WIN32
static_assert(offsetof(ShmHeader, participants) == 40 && sizeof(ShmHeader::Participant) == 272);
static_assert(sizeof(ShmNode) == 32);
#endif
static_assert(offsetof(ShmNode, payload) % std::atomic_ref<uint64_t>::required_alignment == 0);

inline auto Payload(ShmNode* node) noexcept {
    return std::atomic_ref<uint64_t>(node->payload);
}
inline uint32_t BlobOffset(uint64_t bits) noexcept { return static_cast<uint32_t>(bits); }
inline uint32_t ValueSize(uint32_t type, uint64_t bits) noexcept {
    return type == SHMVAR_TYPE_INT || type == SHMVAR_TYPE_DOUBLE ? 8u : static_cast<uint32_t>(bits >> 32);
}

// Hash function: FNV-1a 32-bit (constexpr supported in C++23)
constexpr uint32_t HashKey(std::string_view key) noexcept {
    uint32_t hash = 2166136261u;
    for (char c : key) {
        hash ^= static_cast<uint8_t>(c);
        hash *= 16777619u;
    }
    return hash;
}

// 8-byte alignment helper
constexpr size_t Align8(size_t size) noexcept {
    return (size + 7) & ~static_cast<size_t>(7);
}

} // namespace shm

#endif // SHM_INTERNAL_HPP
