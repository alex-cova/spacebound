// The arithmetic of RSA, which the JVM also replaces with code of its
// own: `Sources/Codegen/FastMethods.swift` lists the methods. A method calls
// its function here first, and goes on with the bytecode of the JDK if that
// returns 0 or NULL, as it does for sizes and processors that it does not know.
// The callers in the JDK have checked all lengths. Nothing here waits, calls
// Java, or makes an object before it is done with those it was given.

#include "internal/object.h"

// ---------------------------------------------------------------------------
// BigInteger: numbers are arrays of `int`, the highest first.

#define FAST_LIMBS 256

static void fast_limbs(uint64_t *to, const uint32_t *from, int limbs) {
    for (int i = 0; i < limbs; i++) {
        to[i] = (uint64_t)from[2 * (limbs - i) - 2] << 32 | from[2 * (limbs - i) - 1];
    }
}

// a * b / 2^(64 * limbs) modulo n. All steps are the same for all numbers of a
// size, so that the time says nothing about a key.
static void *fast_montgomery(void *a, void *b, void *n, int length, int64_t inverse, void *product) {
    int limbs = length / 2;
    if (length % 2 || limbs > FAST_LIMBS || limbs < 1 || !product || array_length_of(product) < length) {
        return NULL;
    }
    uint64_t x[FAST_LIMBS], y[FAST_LIMBS], m[FAST_LIMBS], t[FAST_LIMBS + 2] = {0};
    fast_limbs(x, (uint32_t *)ARRAY_DATA(a), limbs);
    fast_limbs(y, (uint32_t *)ARRAY_DATA(b), limbs);
    fast_limbs(m, (uint32_t *)ARRAY_DATA(n), limbs);
    for (int i = 0; i < limbs; i++) {
        unsigned __int128 carry = 0;
        for (int j = 0; j < limbs; j++) {
            carry += (unsigned __int128)x[j] * y[i] + t[j];
            t[j] = (uint64_t)carry;
            carry >>= 64;
        }
        carry += t[limbs];
        t[limbs] = (uint64_t)carry;
        t[limbs + 1] = (uint64_t)(carry >> 64);
        uint64_t q = t[0] * (uint64_t)inverse;
        carry = ((unsigned __int128)q * m[0] + t[0]) >> 64;
        for (int j = 1; j < limbs; j++) {
            carry += (unsigned __int128)q * m[j] + t[j];
            t[j - 1] = (uint64_t)carry;
            carry >>= 64;
        }
        carry += t[limbs];
        t[limbs - 1] = (uint64_t)carry;
        t[limbs] = t[limbs + 1] + (uint64_t)(carry >> 64);
    }
    uint64_t less[FAST_LIMBS], borrow = 0;
    for (int i = 0; i < limbs; i++) {
        unsigned __int128 d = (unsigned __int128)t[i] - m[i] - borrow;
        less[i] = (uint64_t)d;
        borrow = (uint64_t)(d >> 64) & 1;
    }
    uint64_t keep = 0 - (uint64_t)(t[limbs] < borrow); // all ones if t < n
    uint32_t *out = (uint32_t *)ARRAY_DATA(product);
    for (int i = 0; i < limbs; i++) {
        uint64_t v = (t[i] & keep) | (less[i] & ~keep);
        out[2 * (limbs - i) - 1] = (uint32_t)v;
        out[2 * (limbs - i) - 2] = (uint32_t)(v >> 32);
    }
    return product;
}

void *spacebound_fast_montgomery_multiply(
    void *a, void *b, void *n, int length, int64_t inverse, void *product
) {
    return fast_montgomery(a, b, n, length, inverse, product);
}

void *spacebound_fast_montgomery_square(void *a, void *n, int length, int64_t inverse, void *product) {
    return fast_montgomery(a, a, n, length, inverse, product);
}

void *spacebound_fast_multiply(void *a, int length_a, void *b, int length_b, void *product) {
    if (length_a < 1 || length_b < 1 || !product || array_length_of(product) < length_a + length_b) {
        return NULL;
    }
    const uint32_t *x = (uint32_t *)ARRAY_DATA(a), *y = (uint32_t *)ARRAY_DATA(b);
    uint32_t *out = (uint32_t *)ARRAY_DATA(product);
    if (out == x || out == y) {
        return NULL;
    }
    memset(out, 0, sizeof(uint32_t) * (size_t)(length_a + length_b));
    for (int i = length_a - 1; i >= 0; i--) {
        uint64_t carry = 0;
        for (int j = length_b - 1; j >= 0; j--) {
            carry += (uint64_t)x[i] * y[j] + out[i + j + 1];
            out[i + j + 1] = (uint32_t)carry;
            carry >>= 32;
        }
        out[i] = (uint32_t)carry;
    }
    return product;
}

void *spacebound_fast_square(void *a, int length, void *product, int product_length) {
    (void)product_length;
    return spacebound_fast_multiply(a, length, a, length, product);
}
