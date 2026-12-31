#ifndef FT_CRING_H
#define FT_CRING_H

#include <stddef.h>
#include <stdint.h>

typedef struct FTPCMRing FTPCMRing;

FTPCMRing *ft_ring_create(size_t capacity);
void ft_ring_destroy(FTPCMRing *ring);
size_t ft_ring_write(FTPCMRing *ring, const float *source, size_t frames);
size_t ft_ring_read(FTPCMRing *ring, float *destination, size_t frames);
uint64_t ft_ring_dropped(const FTPCMRing *ring);

#endif
