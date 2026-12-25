#ifndef _STDATOMIC_H
#define _STDATOMIC_H
#include <stddef.h>
#include <stdint.h>
// All of them are memory_order_seq_cst, as wasm has no others
typedef enum {
	memory_order_relaxed, memory_order_consume, memory_order_acquire, memory_order_release, memory_order_acq_rel, memory_order_seq_cst
} memory_order;

#define ATOMIC_BOOL_LOCK_FREE 2
#define ATOMIC_CHAR_LOCK_FREE 2
#define ATOMIC_CHAR16_T_LOCK_FREE 2
#define ATOMIC_CHAR32_T_LOCK_FREE 2
#define ATOMIC_WCHAR_T_LOCK_FREE 2
#define ATOMIC_SHORT_LOCK_FREE 2
#define ATOMIC_INT_LOCK_FREE 2
#define ATOMIC_LONG_LOCK_FREE 2
#define ATOMIC_LLONG_LOCK_FREE 2
#define ATOMIC_POINTER_LOCK_FREE 2
#define atomic_is_lock_free(p) __builtin_atomic_lockfree(p)

typedef _Atomic _Bool atomic_bool;
typedef _Atomic char atomic_char;
typedef _Atomic signed char atomic_schar;
typedef _Atomic unsigned char atomic_uchar;
typedef _Atomic short atomic_short;
typedef _Atomic unsigned short atomic_ushort;
typedef _Atomic int atomic_int;
typedef _Atomic unsigned atomic_uint;
typedef _Atomic long atomic_long;
typedef _Atomic unsigned long atomic_ulong;
typedef _Atomic long long atomic_llong;
typedef _Atomic unsigned long long atomic_ullong;
typedef _Atomic uint_least16_t atomic_char16_t;
typedef _Atomic uint_least32_t atomic_char32_t;
typedef _Atomic wchar_t atomic_wchar_t;
typedef _Atomic int_least8_t atomic_int_least8_t;
typedef _Atomic uint_least8_t atomic_uint_least8_t;
typedef _Atomic int_least16_t atomic_int_least16_t;
typedef _Atomic uint_least16_t atomic_uint_least16_t;
typedef _Atomic int_least32_t atomic_int_least32_t;
typedef _Atomic uint_least32_t atomic_uint_least32_t;
typedef _Atomic int_least64_t atomic_int_least64_t;
typedef _Atomic uint_least64_t atomic_uint_least64_t;
typedef _Atomic int_fast8_t atomic_int_fast8_t;
typedef _Atomic uint_fast8_t atomic_uint_fast8_t;
typedef _Atomic int_fast16_t atomic_int_fast16_t;
typedef _Atomic uint_fast16_t atomic_uint_fast16_t;
typedef _Atomic int_fast32_t atomic_int_fast32_t;
typedef _Atomic uint_fast32_t atomic_uint_fast32_t;
typedef _Atomic int_fast64_t atomic_int_fast64_t;
typedef _Atomic uint_fast64_t atomic_uint_fast64_t;
typedef _Atomic intptr_t atomic_intptr_t;
typedef _Atomic uintptr_t atomic_uintptr_t;
typedef _Atomic size_t atomic_size_t;
typedef _Atomic ptrdiff_t atomic_ptrdiff_t;
typedef _Atomic intmax_t atomic_intmax_t;
typedef _Atomic uintmax_t atomic_uintmax_t;

#define ATOMIC_VAR_INIT(v) (v)
#define atomic_init(p, v) ((void)(*(p) = (v)))
#define kill_dependency(v) (v)

// what's _explicit has an order too, which is worked out but not used
#define atomic_store(p, v) ((void)(*(p) = (v)))
#define atomic_store_explicit(p, v, o) ((void)(o), atomic_store(p, v))
#define atomic_load(p) ((void)0, *(p))
#define atomic_load_explicit(p, o) ((void)(o), *(p))
#define atomic_exchange(p, v) __builtin_atomic_swap(p, v)
#define atomic_exchange_explicit(p, v, o) ((void)(o), atomic_exchange(p, v))
#define atomic_compare_exchange_strong(p, e, v) __builtin_atomic_cas(p, e, v)
#define atomic_compare_exchange_strong_explicit(p, e, v, o, f) ((void)(o), (void)(f), atomic_compare_exchange_strong(p, e, v))
#define atomic_compare_exchange_weak(p, e, v) atomic_compare_exchange_strong(p, e, v)
#define atomic_compare_exchange_weak_explicit(p, e, v, o, f) atomic_compare_exchange_strong_explicit(p, e, v, o, f)
#define atomic_fetch_add(p, v) __builtin_atomic_add(p, v)
#define atomic_fetch_add_explicit(p, v, o) ((void)(o), atomic_fetch_add(p, v))
#define atomic_fetch_sub(p, v) __builtin_atomic_sub(p, v)
#define atomic_fetch_sub_explicit(p, v, o) ((void)(o), atomic_fetch_sub(p, v))
#define atomic_fetch_or(p, v) __builtin_atomic_or(p, v)
#define atomic_fetch_or_explicit(p, v, o) ((void)(o), atomic_fetch_or(p, v))
#define atomic_fetch_xor(p, v) __builtin_atomic_xor(p, v)
#define atomic_fetch_xor_explicit(p, v, o) ((void)(o), atomic_fetch_xor(p, v))
#define atomic_fetch_and(p, v) __builtin_atomic_and(p, v)
#define atomic_fetch_and_explicit(p, v, o) ((void)(o), atomic_fetch_and(p, v))

typedef struct { atomic_bool __set; } atomic_flag;
#define ATOMIC_FLAG_INIT { 0 }
_Bool atomic_flag_test_and_set(volatile atomic_flag *);
_Bool atomic_flag_test_and_set_explicit(volatile atomic_flag *, memory_order);
void atomic_flag_clear(volatile atomic_flag *);
void atomic_flag_clear_explicit(volatile atomic_flag *, memory_order);
void atomic_thread_fence(memory_order);
void atomic_signal_fence(memory_order);
#endif
