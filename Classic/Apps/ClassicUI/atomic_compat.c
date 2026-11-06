/*
 * Atomic compatibility stubs for Classic Mac OS
 *
 * Classic Mac OS is single-threaded, so we can implement
 * atomic operations as simple non-atomic equivalents.
 *
 * GCC declares these built-ins but doesn't link them for m68k,
 * so we provide the implementations here.
 */

#include <stdbool.h>

/* __atomic_fetch_add_4 - atomically add to 4-byte integer and return old value */
unsigned int __atomic_fetch_add_4(volatile void* ptr, unsigned int val, int memorder) {
    volatile unsigned int* p = (volatile unsigned int*)ptr;
    unsigned int old = *p;
    *p = old + val;
    return old;
}

/* __atomic_load_4 - atomically load a 4-byte value */
unsigned int __atomic_load_4(const volatile void* ptr, int memorder) {
    const volatile unsigned int* p = (const volatile unsigned int*)ptr;
    return *p;
}

/* __atomic_store_4 - atomically store a 4-byte value */
void __atomic_store_4(volatile void* ptr, unsigned int val, int memorder) {
    volatile unsigned int* p = (volatile unsigned int*)ptr;
    *p = val;
}

/* __atomic_compare_exchange_4 - compare and exchange 4-byte value */
bool __atomic_compare_exchange_4(
    volatile void* ptr,
    void* expected,
    unsigned int desired,
    bool weak,
    int success_memorder,
    int failure_memorder
) {
    volatile unsigned int* p = (volatile unsigned int*)ptr;
    unsigned int* exp = (unsigned int*)expected;

    if (*p == *exp) {
        *p = desired;
        return true;
    } else {
        *exp = *p;
        return false;
    }
}
