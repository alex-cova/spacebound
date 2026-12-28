// The arithmetic of encryption, which the JVM also replaces with code of its
// own: `Sources/Codegen/FastMethods.swift` lists the methods. A method calls
// its function here first, and goes on with the bytecode of the JDK if that
// returns 0 or NULL, as it does for sizes and processors that it does not know.
// The callers in the JDK have checked all lengths. Nothing here waits, calls
// Java, or makes an object before it is done with those it was given.

#if defined(__x86_64__)
#include <immintrin.h>
#elif defined(__aarch64__)
#include <arm_neon.h>
#if defined(__linux__)
#include <sys/auxv.h>
#endif
#endif

static uint32_t fast_big32(const void *from) {
    uint32_t v;
    memcpy(&v, from, 4);
    return __builtin_bswap32(v);
}

static uint64_t fast_big64(const void *from) {
    uint64_t v;
    memcpy(&v, from, 8);
    return __builtin_bswap64(v);
}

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

// ---------------------------------------------------------------------------
// AES and the GCM mode, with the instructions of the processor.

#if defined(__x86_64__)
#define FAST_AES __attribute__((target("aes,ssse3")))
#define FAST_CLMUL __attribute__((target("pclmul,sse2")))
static int fast_has_aes(void) {
    return __builtin_cpu_supports("aes") && __builtin_cpu_supports("ssse3");
}
static int fast_has_clmul(void) {
    return __builtin_cpu_supports("pclmul") != 0;
}

// The words of the keys are numbers, the first byte highest.
FAST_AES static __m128i fast_round_key(const uint32_t *key, int round) {
    return _mm_shuffle_epi8(_mm_loadu_si128((const __m128i *)(key + 4 * round)),
                            _mm_set_epi8(12, 13, 14, 15, 8, 9, 10, 11, 4, 5, 6, 7, 0, 1, 2, 3));
}

FAST_AES static void fast_aes_encrypt(const uint32_t *key, int rounds, const uint8_t *in, uint8_t *out) {
    __m128i s = _mm_xor_si128(_mm_loadu_si128((const __m128i *)in), fast_round_key(key, 0));
    for (int i = 1; i < rounds; i++) {
        s = _mm_aesenc_si128(s, fast_round_key(key, i));
    }
    _mm_storeu_si128((__m128i *)out, _mm_aesenclast_si128(s, fast_round_key(key, rounds)));
}

FAST_AES static void fast_aes_encrypt_many(const uint32_t *key, int rounds, uint8_t *blocks, int count) {
    __m128i s[8], k = fast_round_key(key, 0);
    for (int j = 0; j < count; j++) {
        s[j] = _mm_xor_si128(_mm_loadu_si128((const __m128i *)blocks + j), k);
    }
    for (int i = 1; i < rounds; i++) {
        k = fast_round_key(key, i);
        for (int j = 0; j < count; j++) {
            s[j] = _mm_aesenc_si128(s[j], k);
        }
    }
    k = fast_round_key(key, rounds);
    for (int j = 0; j < count; j++) {
        _mm_storeu_si128((__m128i *)blocks + j, _mm_aesenclast_si128(s[j], k));
    }
}

// The JDK keeps the key of the last round first.
FAST_AES static void fast_aes_decrypt(const uint32_t *key, int rounds, const uint8_t *in, uint8_t *out) {
    __m128i s = _mm_xor_si128(_mm_loadu_si128((const __m128i *)in), fast_round_key(key, 1));
    for (int i = 2; i <= rounds; i++) {
        s = _mm_aesdec_si128(s, fast_round_key(key, i));
    }
    _mm_storeu_si128((__m128i *)out, _mm_aesdeclast_si128(s, fast_round_key(key, 0)));
}

FAST_CLMUL static void fast_clmul(uint64_t a, uint64_t b, uint64_t *low, uint64_t *high) {
    uint64_t both[2];
    _mm_storeu_si128((__m128i *)both,
                     _mm_clmulepi64_si128(_mm_set_epi64x(0, (long long)a), _mm_set_epi64x(0, (long long)b), 0));
    *low = both[0];
    *high = both[1];
}
#elif defined(__aarch64__) && defined(__LITTLE_ENDIAN__)
#if defined(__APPLE__)
#define FAST_AES
#define FAST_CLMUL
static int fast_has_aes(void) {
    return 1; // every Mac with such a processor
}
static int fast_has_clmul(void) {
    return 1;
}
#else
#define FAST_AES __attribute__((target("aes")))
#define FAST_CLMUL __attribute__((target("aes")))
static int fast_has_aes(void) {
    return (getauxval(AT_HWCAP) & (1 << 3)) != 0;
}
static int fast_has_clmul(void) {
    return (getauxval(AT_HWCAP) & (1 << 4)) != 0;
}
#endif

FAST_AES static uint8x16_t fast_round_key(const uint32_t *key, int round) {
    return vrev32q_u8(vreinterpretq_u8_u32(vld1q_u32(key + 4 * round)));
}

FAST_AES static void fast_aes_encrypt(const uint32_t *key, int rounds, const uint8_t *in, uint8_t *out) {
    uint8x16_t s = vld1q_u8(in);
    for (int i = 0; i < rounds - 1; i++) {
        s = vaesmcq_u8(vaeseq_u8(s, fast_round_key(key, i)));
    }
    s = vaeseq_u8(s, fast_round_key(key, rounds - 1));
    vst1q_u8(out, veorq_u8(s, fast_round_key(key, rounds)));
}

FAST_AES static void fast_aes_encrypt_many(const uint32_t *key, int rounds, uint8_t *blocks, int count) {
    uint8x16_t s[8], k;
    for (int j = 0; j < count; j++) {
        s[j] = vld1q_u8(blocks + 16 * j);
    }
    for (int i = 0; i < rounds - 1; i++) {
        k = fast_round_key(key, i);
        for (int j = 0; j < count; j++) {
            s[j] = vaesmcq_u8(vaeseq_u8(s[j], k));
        }
    }
    k = fast_round_key(key, rounds - 1);
    uint8x16_t last = fast_round_key(key, rounds);
    for (int j = 0; j < count; j++) {
        vst1q_u8(blocks + 16 * j, veorq_u8(vaeseq_u8(s[j], k), last));
    }
}

// The JDK keeps the key of the last round first.
FAST_AES static void fast_aes_decrypt(const uint32_t *key, int rounds, const uint8_t *in, uint8_t *out) {
    uint8x16_t s = vld1q_u8(in);
    for (int i = 1; i < rounds; i++) {
        s = vaesimcq_u8(vaesdq_u8(s, fast_round_key(key, i)));
    }
    s = vaesdq_u8(s, fast_round_key(key, rounds));
    vst1q_u8(out, veorq_u8(s, fast_round_key(key, 0)));
}

FAST_CLMUL static void fast_clmul(uint64_t a, uint64_t b, uint64_t *low, uint64_t *high) {
    uint64x2_t both = vreinterpretq_u64_p128(vmull_p64((poly64_t)a, (poly64_t)b));
    *low = vgetq_lane_u64(both, 0);
    *high = vgetq_lane_u64(both, 1);
}
#else
#define FAST_CLMUL
static int fast_has_aes(void) {
    return 0;
}
static int fast_has_clmul(void) {
    return 0;
}
static void fast_aes_encrypt(const uint32_t *key, int rounds, const uint8_t *in, uint8_t *out) {
    (void)key, (void)rounds, (void)in, (void)out;
}
static void fast_aes_encrypt_many(const uint32_t *key, int rounds, uint8_t *blocks, int count) {
    (void)key, (void)rounds, (void)blocks, (void)count;
}
static void fast_aes_decrypt(const uint32_t *key, int rounds, const uint8_t *in, uint8_t *out) {
    (void)key, (void)rounds, (void)in, (void)out;
}
static void fast_clmul(uint64_t a, uint64_t b, uint64_t *low, uint64_t *high) {
    (void)a, (void)b;
    *low = *high = 0;
}
#endif

int spacebound_fast_aes_encrypt(void *key, void *in, int in_at, void *out, int out_at) {
    if (!fast_has_aes()) {
        return 0;
    }
    fast_aes_encrypt((uint32_t *)ARRAY_DATA(key), array_length_of(key) / 4 - 1, (uint8_t *)ARRAY_DATA(in) + in_at,
                     (uint8_t *)ARRAY_DATA(out) + out_at);
    return 1;
}

int spacebound_fast_aes_decrypt(void *key, void *in, int in_at, void *out, int out_at) {
    if (!fast_has_aes()) {
        return 0;
    }
    fast_aes_decrypt((uint32_t *)ARRAY_DATA(key), array_length_of(key) / 4 - 1, (uint8_t *)ARRAY_DATA(in) + in_at,
                     (uint8_t *)ARRAY_DATA(out) + out_at);
    return 1;
}

// The counter mode: each byte with one of the counter's block, which `used`
// says how much of is gone. The cipher is an AESCrypt with its key at
// `key_at`, or this is not for us.
int spacebound_fast_counter_mode(
    void *cipher, void *counter, void *block, int32_t *used, int64_t key_at, void *in, int in_at, int length,
    void *out, int out_at
) {
    if (!cipher || strcmp((*(spacebound_class_t **)cipher)->name, "com/sun/crypto/provider/AESCrypt") != 0
        || !fast_has_aes()) {
        return 0;
    }
    void *key = *(void **)((char *)cipher + key_at);
    const uint32_t *words = (uint32_t *)ARRAY_DATA(key);
    int rounds = array_length_of(key) / 4 - 1, at = *used;
    uint8_t *count = (uint8_t *)ARRAY_DATA(counter), *last = (uint8_t *)ARRAY_DATA(block);
    const uint8_t *from = (uint8_t *)ARRAY_DATA(in) + in_at;
    uint8_t *to = (uint8_t *)ARRAY_DATA(out) + out_at;
    for (; length > 0 && at < 16; length--) {
        *to++ = *from++ ^ last[at++];
    }
    uint64_t high = fast_big64(count), low = fast_big64(count + 8);
    while (length > 0) {
        uint8_t blocks[8 * 16];
        int many = length < 8 * 16 ? (length + 15) / 16 : 8;
        for (int i = 0; i < many; i++) {
            uint64_t both[2] = {__builtin_bswap64(high), __builtin_bswap64(low)};
            memcpy(blocks + 16 * i, both, 16);
            high += ++low == 0;
        }
        fast_aes_encrypt_many(words, rounds, blocks, many);
        int part = length < 16 * many ? length : 16 * many;
        for (int i = 0; i < part; i++) {
            to[i] = from[i] ^ blocks[i];
        }
        to += part;
        from += part;
        length -= part;
        if (!length) {
            memcpy(last, blocks + 16 * (many - 1), 16);
            at = part - 16 * (many - 1);
        }
    }
    uint64_t both[2] = {__builtin_bswap64(high), __builtin_bswap64(low)};
    memcpy(count, both, 16);
    *used = at;
    return 1;
}

// Products of polynomials whose first coefficient is the highest bit, modulo
// x^128 + x^7 + x^2 + x + 1.
FAST_CLMUL static void fast_ghash(const uint8_t *data, int blocks, uint64_t *state, const uint64_t *key) {
    uint64_t y1 = state[0], y0 = state[1], h1 = key[0], h0 = key[1];
    for (; blocks > 0; blocks--, data += 16) {
        y1 ^= fast_big64(data);
        y0 ^= fast_big64(data + 8);
        uint64_t v0, v1, v2, v3, low, high;
        fast_clmul(y0, h0, &v0, &v1);
        fast_clmul(y1, h1, &v2, &v3);
        fast_clmul(y0, h1, &low, &high);
        v1 ^= low;
        v2 ^= high;
        fast_clmul(y1, h0, &low, &high);
        v1 ^= low;
        v2 ^= high;
        v3 = v3 << 1 | v2 >> 63;
        v2 = v2 << 1 | v1 >> 63;
        v1 = v1 << 1 | v0 >> 63;
        v0 <<= 1;
        v2 ^= v0 ^ v0 >> 1 ^ v0 >> 2 ^ v0 >> 7;
        v1 ^= v0 << 63 ^ v0 << 62 ^ v0 << 57;
        y1 = v3 ^ v1 ^ v1 >> 1 ^ v1 >> 2 ^ v1 >> 7;
        y0 = v2 ^ v1 << 63 ^ v1 << 62 ^ v1 << 57;
    }
    state[0] = y1;
    state[1] = y0;
}

int spacebound_fast_ghash(void *data, int at, int blocks, void *state, void *key) {
    if (!fast_has_clmul()) {
        return 0;
    }
    fast_ghash((uint8_t *)ARRAY_DATA(data) + at, blocks, (uint64_t *)ARRAY_DATA(state), (uint64_t *)ARRAY_DATA(key));
    return 1;
}

// ---------------------------------------------------------------------------
// One block of a digest.

#define ROL32(x, n) ((x) << (n) | (x) >> (32 - (n)))
#define ROR32(x, n) ((x) >> (n) | (x) << (32 - (n)))
#define ROR64(x, n) ((x) >> (n) | (x) << (64 - (n)))

int spacebound_fast_sha1(void *state, void *data, int at) {
    uint32_t *h = (uint32_t *)ARRAY_DATA(state), w[80];
    const uint8_t *in = (uint8_t *)ARRAY_DATA(data) + at;
    for (int i = 0; i < 16; i++) {
        w[i] = fast_big32(in + 4 * i);
    }
    for (int i = 16; i < 80; i++) {
        w[i] = ROL32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    for (int i = 0; i < 80; i++) {
        uint32_t f = i < 20 ? ((b & c) | (~b & d)) + 0x5a827999u
            : i < 40 ? (b ^ c ^ d) + 0x6ed9eba1u
            : i < 60 ? ((b & c) | (b & d) | (c & d)) + 0x8f1bbcdcu : (b ^ c ^ d) + 0xca62c1d6u;
        uint32_t next = ROL32(a, 5) + f + e + w[i];
        e = d, d = c, c = ROL32(b, 30), b = a, a = next;
    }
    h[0] += a, h[1] += b, h[2] += c, h[3] += d, h[4] += e;
    return 1;
}

int spacebound_fast_sha256(void *state, void *data, int at) {
    static const uint32_t k[64] = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    };
    uint32_t *h = (uint32_t *)ARRAY_DATA(state), w[64], v[8];
    const uint8_t *in = (uint8_t *)ARRAY_DATA(data) + at;
    for (int i = 0; i < 16; i++) {
        w[i] = fast_big32(in + 4 * i);
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ROR32(w[i - 15], 7) ^ ROR32(w[i - 15], 18) ^ w[i - 15] >> 3;
        uint32_t s1 = ROR32(w[i - 2], 17) ^ ROR32(w[i - 2], 19) ^ w[i - 2] >> 10;
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    memcpy(v, h, sizeof v);
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = ROR32(v[4], 6) ^ ROR32(v[4], 11) ^ ROR32(v[4], 25);
        uint32_t t1 = v[7] + s1 + ((v[4] & v[5]) ^ (~v[4] & v[6])) + k[i] + w[i];
        uint32_t s0 = ROR32(v[0], 2) ^ ROR32(v[0], 13) ^ ROR32(v[0], 22);
        uint32_t t2 = s0 + ((v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]));
        v[7] = v[6], v[6] = v[5], v[5] = v[4], v[4] = v[3] + t1;
        v[3] = v[2], v[2] = v[1], v[1] = v[0], v[0] = t1 + t2;
    }
    for (int i = 0; i < 8; i++) {
        h[i] += v[i];
    }
    return 1;
}

int spacebound_fast_sha512(void *state, void *data, int at) {
    static const uint64_t k[80] = {
        0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
        0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
        0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
        0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
        0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
        0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
        0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
        0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
        0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
        0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
        0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
        0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
        0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
        0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
        0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
        0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
        0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
        0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
        0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
        0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
    };
    uint64_t *h = (uint64_t *)ARRAY_DATA(state), w[80], v[8];
    const uint8_t *in = (uint8_t *)ARRAY_DATA(data) + at;
    for (int i = 0; i < 16; i++) {
        w[i] = fast_big64(in + 8 * i);
    }
    for (int i = 16; i < 80; i++) {
        uint64_t s0 = ROR64(w[i - 15], 1) ^ ROR64(w[i - 15], 8) ^ w[i - 15] >> 7;
        uint64_t s1 = ROR64(w[i - 2], 19) ^ ROR64(w[i - 2], 61) ^ w[i - 2] >> 6;
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    memcpy(v, h, sizeof v);
    for (int i = 0; i < 80; i++) {
        uint64_t s1 = ROR64(v[4], 14) ^ ROR64(v[4], 18) ^ ROR64(v[4], 41);
        uint64_t t1 = v[7] + s1 + ((v[4] & v[5]) ^ (~v[4] & v[6])) + k[i] + w[i];
        uint64_t s0 = ROR64(v[0], 28) ^ ROR64(v[0], 34) ^ ROR64(v[0], 39);
        uint64_t t2 = s0 + ((v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]));
        v[7] = v[6], v[6] = v[5], v[5] = v[4], v[4] = v[3] + t1;
        v[3] = v[2], v[2] = v[1], v[1] = v[0], v[0] = t1 + t2;
    }
    for (int i = 0; i < 8; i++) {
        h[i] += v[i];
    }
    return 1;
}

int spacebound_fast_md5(void *state, void *data, int at) {
    static const uint32_t k[64] = {
        0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
        0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
        0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
        0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
        0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
        0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
        0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
        0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
    };
    static const uint8_t turns[4][4] = {{7, 12, 17, 22}, {5, 9, 14, 20}, {4, 11, 16, 23}, {6, 10, 15, 21}};
    uint32_t *h = (uint32_t *)ARRAY_DATA(state), w[16];
    memcpy(w, ARRAY_DATA(data) + at, sizeof w);
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
    for (int i = 0; i < 64; i++) {
        uint32_t f;
        int word;
        switch (i / 16) {
        case 0: f = (b & c) | (~b & d), word = i; break;
        case 1: f = (d & b) | (~d & c), word = (5 * i + 1) % 16; break;
        case 2: f = b ^ c ^ d, word = (3 * i + 5) % 16; break;
        default: f = c ^ (b | ~d), word = 7 * i % 16; break;
        }
        uint32_t sum = a + f + k[i] + w[word];
        a = d, d = c, c = b, b += ROL32(sum, turns[i / 16][i % 4]);
    }
    h[0] += a, h[1] += b, h[2] += c, h[3] += d;
    return 1;
}
