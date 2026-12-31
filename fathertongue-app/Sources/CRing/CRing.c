#include "CRing.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// One producer (the HAL callback), one consumer. Storage is allocated before
// capture starts. A release-store publishes each side's completed copy.
struct FTPCMRing {
    size_t capacity;
    _Atomic uint64_t written;
    _Atomic uint64_t read;
    _Atomic uint64_t dropped;
    float samples[];
};

FTPCMRing *ft_ring_create(size_t capacity) {
    if (!capacity || capacity > 1000000) return NULL;
    FTPCMRing *ring = calloc(1, sizeof(*ring) + capacity * sizeof(float));
    if (ring) {
        ring->capacity = capacity;
        atomic_init(&ring->written, 0);
        atomic_init(&ring->read, 0);
        atomic_init(&ring->dropped, 0);
    }
    return ring;
}

void ft_ring_destroy(FTPCMRing *ring) { free(ring); }

size_t ft_ring_write(FTPCMRing *ring, const float *source, size_t frames) {
    uint64_t written = atomic_load_explicit(&ring->written, memory_order_relaxed);
    uint64_t read = atomic_load_explicit(&ring->read, memory_order_acquire);
    size_t room = ring->capacity - (size_t)(written - read);
    size_t count = frames < room ? frames : room;
    size_t offset = (size_t)(written % ring->capacity);
    size_t tail = ring->capacity - offset;
    if (tail > count) tail = count;
    memcpy(ring->samples + offset, source, tail * sizeof(float));
    memcpy(ring->samples, source + tail, (count - tail) * sizeof(float));
    atomic_store_explicit(&ring->written, written + count, memory_order_release);
    if (count < frames) atomic_fetch_add_explicit(&ring->dropped, frames - count, memory_order_relaxed);
    return count;
}

size_t ft_ring_read(FTPCMRing *ring, float *destination, size_t frames) {
    uint64_t read = atomic_load_explicit(&ring->read, memory_order_relaxed);
    uint64_t written = atomic_load_explicit(&ring->written, memory_order_acquire);
    size_t ready = (size_t)(written - read);
    size_t count = ready < frames ? ready : frames;
    size_t offset = (size_t)(read % ring->capacity);
    size_t tail = ring->capacity - offset;
    if (tail > count) tail = count;
    memcpy(destination, ring->samples + offset, tail * sizeof(float));
    memcpy(destination + tail, ring->samples, (count - tail) * sizeof(float));
    atomic_store_explicit(&ring->read, read + count, memory_order_release);
    return count;
}

uint64_t ft_ring_dropped(const FTPCMRing *ring) {
    return atomic_load_explicit(&ring->dropped, memory_order_relaxed);
}
