// hdr_histogram.c includes this where it gives up on a compiler it doesn't know
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#define hdr_atomic_load_pointer(p) ((void *)atomic_load((_Atomic uintptr_t *)(p)))
#define hdr_atomic_store_pointer(p, v) atomic_store((_Atomic uintptr_t *)(p), (uintptr_t)(v))
#define hdr_atomic_load_64(p) atomic_load((_Atomic int64_t *)(p))
#define hdr_atomic_store_64(p, v) atomic_store((_Atomic int64_t *)(p), v)
#define hdr_atomic_exchange_64(p, v) atomic_exchange((_Atomic int64_t *)(p), v)
#define hdr_atomic_add_fetch_64(p, v) (atomic_fetch_add((_Atomic int64_t *)(p), v) + (v))
#define hdr_atomic_compare_exchange_64(p, old, v) atomic_compare_exchange_strong((_Atomic int64_t *)(p), old, v)
