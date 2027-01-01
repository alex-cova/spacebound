// The inner loops of AES in counter mode and of GHASH, which the JVM replaces
// with instructions of the processor too. Without them the JDK's own TLS moves
// a few megabytes a second. A processor without the instructions gets the same
// answers from the C below.

#include "internal/object.h"

#if defined(__aarch64__)
#include <arm_neon.h>
#ifdef __linux__
#include <sys/auxv.h>
#endif
#define SB_AES_HARDWARE __attribute__((target("aes")))
typedef uint8x16_t sb_block_t;
#elif defined(__x86_64__)
#include <immintrin.h>
#define SB_AES_HARDWARE __attribute__((target("aes,pclmul,ssse3")))
typedef __m128i sb_block_t;
#endif

// The longest key schedule: 14 rounds and the first key.
#define SB_AES_KEYS 15

static int sb_aes_has_hardware(void) {
#if defined(__aarch64__) && defined(__APPLE__)
    return 1;
#elif defined(__aarch64__) && defined(__linux__)
    // HWCAP_AES and HWCAP_PMULL.
    return (getauxval(AT_HWCAP) & 0x18) == 0x18;
#elif defined(__x86_64__)
    return __builtin_cpu_supports("aes") && __builtin_cpu_supports("pclmul") && __builtin_cpu_supports("ssse3");
#else
    return 0;
#endif
}

static uint64_t sb_load_big(const uint8_t *bytes) {
    uint64_t value = 0;
    for (int i = 0; i < 8; i++) {
        value = value << 8 | bytes[i];
    }
    return value;
}

static void sb_store_big(uint8_t *bytes, uint64_t value) {
    for (int i = 7; i >= 0; i--) {
        bytes[i] = (uint8_t)value;
        value >>= 8;
    }
}

// Adds one to the 128 bits of the counter, as CounterMode does.
static void sb_aes_count(uint8_t *counter) {
    for (int i = 15; i >= 0 && ++counter[i] == 0; i--) {
    }
}

static const uint8_t sb_aes_sbox[256] = {
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
};

static uint8_t sb_aes_twice(uint8_t value) {
    return (uint8_t)(value << 1 ^ (value >> 7) * 0x1b);
}

static void sb_aes_block_portable(const uint8_t *keys, int rounds, const uint8_t *in, uint8_t *out) {
    uint8_t state[16];
    for (int i = 0; i < 16; i++) {
        state[i] = in[i] ^ keys[i];
    }
    for (int round = 1; round <= rounds; round++) {
        uint8_t moved[16];
        // SubBytes and ShiftRows.
        for (int i = 0; i < 16; i++) {
            moved[i] = sb_aes_sbox[state[(i + 4 * (i % 4)) % 16]];
        }
        for (int column = 0; column < 16; column += 4) {
            uint8_t *a = moved + column;
            uint8_t all = a[0] ^ a[1] ^ a[2] ^ a[3];
            for (int i = 0; i < 4; i++) {
                uint8_t mixed = round == rounds ? a[i] : (uint8_t)(a[i] ^ all ^ sb_aes_twice(a[i] ^ a[(i + 1) % 4]));
                state[column + i] = mixed ^ keys[16 * round + column + i];
            }
        }
    }
    memcpy(out, state, 16);
}

#ifdef SB_AES_HARDWARE

#if defined(__aarch64__)
SB_AES_HARDWARE static inline sb_block_t sb_load(const uint8_t *bytes) {
    return vld1q_u8(bytes);
}
SB_AES_HARDWARE static inline void sb_store(uint8_t *bytes, sb_block_t block) {
    vst1q_u8(bytes, block);
}
SB_AES_HARDWARE static inline sb_block_t sb_xor(sb_block_t a, sb_block_t b) {
    return veorq_u8(a, b);
}
SB_AES_HARDWARE static inline sb_block_t sb_reverse_bits(sb_block_t a) {
    return vrbitq_u8(a);
}
// The product of one half of a and one of b: 0 is the low half.
SB_AES_HARDWARE static inline sb_block_t sb_multiply(sb_block_t a, int i, sb_block_t b, int j) {
    uint64x2_t x = vreinterpretq_u64_u8(a);
    uint64x2_t y = vreinterpretq_u64_u8(b);
    poly64_t left = (poly64_t)(i ? vgetq_lane_u64(x, 1) : vgetq_lane_u64(x, 0));
    poly64_t right = (poly64_t)(j ? vgetq_lane_u64(y, 1) : vgetq_lane_u64(y, 0));
    return vreinterpretq_u8_p128(vmull_p64(left, right));
}
// Both halves of a block moved, with zeros coming in.
SB_AES_HARDWARE static inline sb_block_t sb_up(sb_block_t a) {
    return vextq_u8(vdupq_n_u8(0), a, 8);
}
SB_AES_HARDWARE static inline sb_block_t sb_down(sb_block_t a) {
    return vextq_u8(a, vdupq_n_u8(0), 8);
}
SB_AES_HARDWARE static inline sb_block_t sb_small(uint64_t value) {
    return vreinterpretq_u8_u64(vcombine_u64(vcreate_u64(value), vcreate_u64(0)));
}
SB_AES_HARDWARE static inline void sb_encrypt_four(const sb_block_t *keys, int rounds, sb_block_t *blocks) {
    for (int round = 0; round < rounds - 1; round++) {
        for (int i = 0; i < 4; i++) {
            blocks[i] = vaesmcq_u8(vaeseq_u8(blocks[i], keys[round]));
        }
    }
    for (int i = 0; i < 4; i++) {
        blocks[i] = veorq_u8(vaeseq_u8(blocks[i], keys[rounds - 1]), keys[rounds]);
    }
}
#else
SB_AES_HARDWARE static inline sb_block_t sb_load(const uint8_t *bytes) {
    return _mm_loadu_si128((const __m128i *)bytes);
}
SB_AES_HARDWARE static inline void sb_store(uint8_t *bytes, sb_block_t block) {
    _mm_storeu_si128((__m128i *)bytes, block);
}
SB_AES_HARDWARE static inline sb_block_t sb_xor(sb_block_t a, sb_block_t b) {
    return _mm_xor_si128(a, b);
}
SB_AES_HARDWARE static inline sb_block_t sb_reverse_bits(sb_block_t a) {
    // The bits of each half of a byte, reversed.
    const __m128i reversed = _mm_setr_epi8(0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15);
    const __m128i low = _mm_set1_epi8(15);
    __m128i first = _mm_shuffle_epi8(reversed, _mm_and_si128(a, low));
    __m128i second = _mm_shuffle_epi8(reversed, _mm_and_si128(_mm_srli_epi16(a, 4), low));
    return _mm_or_si128(_mm_slli_epi16(first, 4), second);
}
SB_AES_HARDWARE static inline sb_block_t sb_multiply(sb_block_t a, int i, sb_block_t b, int j) {
    if (i) {
        a = _mm_srli_si128(a, 8);
    }
    if (j) {
        b = _mm_srli_si128(b, 8);
    }
    return _mm_clmulepi64_si128(a, b, 0);
}
SB_AES_HARDWARE static inline sb_block_t sb_up(sb_block_t a) {
    return _mm_slli_si128(a, 8);
}
SB_AES_HARDWARE static inline sb_block_t sb_down(sb_block_t a) {
    return _mm_srli_si128(a, 8);
}
SB_AES_HARDWARE static inline sb_block_t sb_small(uint64_t value) {
    return _mm_set_epi64x(0, (long long)value);
}
SB_AES_HARDWARE static inline void sb_encrypt_four(const sb_block_t *keys, int rounds, sb_block_t *blocks) {
    for (int i = 0; i < 4; i++) {
        blocks[i] = _mm_xor_si128(blocks[i], keys[0]);
    }
    for (int round = 1; round < rounds; round++) {
        for (int i = 0; i < 4; i++) {
            blocks[i] = _mm_aesenc_si128(blocks[i], keys[round]);
        }
    }
    for (int i = 0; i < 4; i++) {
        blocks[i] = _mm_aesenclast_si128(blocks[i], keys[rounds]);
    }
}
#endif

// Encrypts whole groups of four blocks, and answers how many bytes that was.
SB_AES_HARDWARE static int sb_aes_ctr_fours(
    const uint8_t *keys, int rounds, uint8_t *counter, const uint8_t *in, uint8_t *out, int length) {
    sb_block_t schedule[SB_AES_KEYS];
    for (int i = 0; i <= rounds; i++) {
        schedule[i] = sb_load(keys + 16 * i);
    }
    int done = 0;
    for (; done + 64 <= length; done += 64) {
        sb_block_t blocks[4];
        for (int i = 0; i < 4; i++) {
            blocks[i] = sb_load(counter);
            sb_aes_count(counter);
        }
        sb_encrypt_four(schedule, rounds, blocks);
        for (int i = 0; i < 4; i++) {
            sb_store(out + done + 16 * i, sb_xor(blocks[i], sb_load(in + done + 16 * i)));
        }
    }
    return done;
}

// Adds the 256 bits of a times b to low, middle and high.
SB_AES_HARDWARE static inline void sb_ghash_product(
    sb_block_t a, sb_block_t b, sb_block_t *low, sb_block_t *middle, sb_block_t *high) {
    *low = sb_xor(*low, sb_multiply(a, 0, b, 0));
    *middle = sb_xor(*middle, sb_xor(sb_multiply(a, 0, b, 1), sb_multiply(a, 1, b, 0)));
    *high = sb_xor(*high, sb_multiply(a, 1, b, 1));
}

// Takes such a sum modulo x^128 + x^7 + x^2 + x + 1.
SB_AES_HARDWARE static inline sb_block_t sb_ghash_reduce(sb_block_t low, sb_block_t middle, sb_block_t high) {
    low = sb_xor(low, sb_up(middle));
    high = sb_xor(high, sb_down(middle));
    sb_block_t polynomial = sb_small(0x87);
    sb_block_t top = sb_multiply(high, 1, polynomial, 0);
    low = sb_xor(low, sb_up(top));
    high = sb_xor(high, sb_down(top));
    return sb_xor(low, sb_multiply(high, 0, polynomial, 0));
}

// GHASH counts the bits of a byte from the top. With them reversed, bit i of a
// block is the coefficient of x^i, which carry-less multiplication expects.
SB_AES_HARDWARE static void sb_ghash_hardware(uint8_t *state, const uint8_t *key, const uint8_t *data, int blocks) {
    // powers[i] is the key to the power i + 1.
    sb_block_t powers[4];
    powers[0] = sb_reverse_bits(sb_load(key));
    for (int i = 1; i < 4 && blocks >= 4; i++) {
        sb_block_t low = sb_small(0), middle = sb_small(0), high = sb_small(0);
        sb_ghash_product(powers[i - 1], powers[0], &low, &middle, &high);
        powers[i] = sb_ghash_reduce(low, middle, high);
    }
    sb_block_t hash = sb_reverse_bits(sb_load(state));
    for (; blocks >= 4; blocks -= 4, data += 64) {
        sb_block_t low = sb_small(0), middle = sb_small(0), high = sb_small(0);
        sb_ghash_product(sb_xor(hash, sb_reverse_bits(sb_load(data))), powers[3], &low, &middle, &high);
        for (int i = 1; i < 4; i++) {
            sb_ghash_product(sb_reverse_bits(sb_load(data + 16 * i)), powers[3 - i], &low, &middle, &high);
        }
        hash = sb_ghash_reduce(low, middle, high);
    }
    for (; blocks > 0; blocks--, data += 16) {
        sb_block_t low = sb_small(0), middle = sb_small(0), high = sb_small(0);
        sb_ghash_product(sb_xor(hash, sb_reverse_bits(sb_load(data))), powers[0], &low, &middle, &high);
        hash = sb_ghash_reduce(low, middle, high);
    }
    sb_store(state, sb_reverse_bits(hash));
}

#endif

// The multiplication of the JDK's GHASH, bit by bit.
static void sb_ghash_portable(uint64_t *state, const uint64_t *key, const uint8_t *data, int blocks) {
    for (; blocks > 0; blocks--, data += 16) {
        uint64_t x[2] = {state[0] ^ sb_load_big(data), state[1] ^ sb_load_big(data + 8)};
        uint64_t high = 0, low = 0, vh = key[0], vl = key[1];
        for (int i = 0; i < 128; i++) {
            uint64_t take = -(x[i / 64] >> (63 - i % 64) & 1);
            high ^= vh & take;
            low ^= vl & take;
            uint64_t carry = -(vl & 1);
            vl = vl >> 1 | vh << 63;
            vh = vh >> 1 ^ (carry & 0xe100000000000000ULL);
        }
        state[0] = high;
        state[1] = low;
    }
}

// CounterMode.implCrypt for AES. `schedule` has the words of the round keys, and
// `used` says how much of the last encrypted counter is spent; the new value is
// the result. CounterMode has checked the bounds.
int spacebound_aes_ctr(
    void *schedule, int rounds, void *counter, void *encrypted, int used, void *in, int in_from, int length,
    void *out, int out_from) {
    uint8_t keys[16 * SB_AES_KEYS];
    const int32_t *words = (const int32_t *)ARRAY_DATA(schedule);
    for (int i = 0; i < 4 * (rounds + 1); i++) {
        uint32_t word = (uint32_t)words[i];
        keys[4 * i] = (uint8_t)(word >> 24);
        keys[4 * i + 1] = (uint8_t)(word >> 16);
        keys[4 * i + 2] = (uint8_t)(word >> 8);
        keys[4 * i + 3] = (uint8_t)word;
    }
    uint8_t *count = (uint8_t *)ARRAY_DATA(counter);
    uint8_t *stream = (uint8_t *)ARRAY_DATA(encrypted);
    const uint8_t *from = (const uint8_t *)ARRAY_DATA(in) + in_from;
    uint8_t *to = (uint8_t *)ARRAY_DATA(out) + out_from;
    int hardware = sb_aes_has_hardware();
    int done = 0;
    while (done < length) {
        if (used >= 16) {
#ifdef SB_AES_HARDWARE
            if (hardware && length - done >= 64) {
                done += sb_aes_ctr_fours(keys, rounds, count, from + done, to + done, length - done);
                continue;
            }
#endif
            sb_aes_block_portable(keys, rounds, count, stream);
            sb_aes_count(count);
            used = 0;
        }
        to[done] = from[done] ^ stream[used++];
        done++;
    }
    return used;
}

// GHASH.processBlocks. The state and the key are two longs each.
void spacebound_ghash_blocks(void *data, int from, int blocks, void *state, void *key) {
    uint64_t *longs = (uint64_t *)ARRAY_DATA(state);
    const uint64_t *subkey = (const uint64_t *)ARRAY_DATA(key);
    const uint8_t *bytes = (const uint8_t *)ARRAY_DATA(data) + from;
#ifdef SB_AES_HARDWARE
    if (sb_aes_has_hardware()) {
        uint8_t hash[16], h[16];
        sb_store_big(hash, longs[0]);
        sb_store_big(hash + 8, longs[1]);
        sb_store_big(h, subkey[0]);
        sb_store_big(h + 8, subkey[1]);
        sb_ghash_hardware(hash, h, bytes, blocks);
        longs[0] = sb_load_big(hash);
        longs[1] = sb_load_big(hash + 8);
        return;
    }
#endif
    sb_ghash_portable(longs, subkey, bytes, blocks);
}
