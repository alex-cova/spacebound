// Expands DEFLATE data (RFC 1951) of which the size is known, for the files of
// the image and the texts of its languages. The system's zlib is not certain to
// be there.

#include "internal/inflate.h"

typedef struct {
    const unsigned char *in;
    size_t in_size, in_at;
    unsigned char *out;
    size_t out_size, out_at;
    uint32_t bits;
    int bit_count;
    int failed;
} inflate_state_t;

// How many codes there are of each length, and the symbols in order of code.
typedef struct {
    uint16_t counts[16];
    uint16_t symbols[288];
} inflate_codes_t;

static unsigned inflate_bits(inflate_state_t *s, int count) {
    while (s->bit_count < count) {
        if (s->in_at == s->in_size) {
            s->failed = 1;
            return 0;
        }
        s->bits |= (uint32_t)s->in[s->in_at++] << s->bit_count;
        s->bit_count += 8;
    }
    unsigned value = s->bits & ((1u << count) - 1);
    s->bits >>= count;
    s->bit_count -= count;
    return value;
}

static int inflate_symbol(inflate_state_t *s, const inflate_codes_t *codes) {
    int code = 0, first = 0, index = 0;
    for (int length = 1; length < 16 && !s->failed; length++) {
        code |= (int)inflate_bits(s, 1);
        int count = codes->counts[length];
        if (code - count < first) {
            return codes->symbols[index + (code - first)];
        }
        index += count;
        first = (first + count) << 1;
        code <<= 1;
    }
    s->failed = 1;
    return 0;
}

static void inflate_make_codes(inflate_codes_t *codes, const unsigned char *lengths, int count) {
    uint16_t starts[16] = {0};
    memset(codes->counts, 0, sizeof(codes->counts));
    for (int i = 0; i < count; i++) {
        codes->counts[lengths[i]]++;
    }
    codes->counts[0] = 0;
    for (int i = 1; i < 15; i++) {
        starts[i + 1] = (uint16_t)(starts[i] + codes->counts[i]);
    }
    for (int i = 0; i < count; i++) {
        if (lengths[i]) {
            codes->symbols[starts[lengths[i]]++] = (uint16_t)i;
        }
    }
}

static void inflate_block(inflate_state_t *s, const inflate_codes_t *literals, const inflate_codes_t *distances) {
    static const uint16_t length_base[29] = {
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258};
    static const uint8_t length_bits[29] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0};
    static const uint16_t distance_base[30] = {1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513,
        769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577};
    while (!s->failed) {
        int symbol = inflate_symbol(s, literals);
        if (symbol < 256) {
            if (s->failed || s->out_at == s->out_size) {
                s->failed = 1;
                return;
            }
            s->out[s->out_at++] = (unsigned char)symbol;
            continue;
        }
        if (symbol == 256) {
            return;
        }
        symbol -= 257;
        if (symbol >= 29) {
            break;
        }
        size_t length = length_base[symbol] + inflate_bits(s, length_bits[symbol]);
        int far = inflate_symbol(s, distances);
        if (far >= 30) {
            break;
        }
        size_t distance = distance_base[far] + inflate_bits(s, far < 2 ? 0 : far / 2 - 1);
        if (s->failed || distance > s->out_at || length > s->out_size - s->out_at) {
            break;
        }
        for (; length > 0; length--, s->out_at++) {
            s->out[s->out_at] = s->out[s->out_at - distance];
        }
    }
    s->failed = 1;
}

// Whether `in` holds exactly the rest of `out`, which then has it. The first
// `known` bytes are there already, and `in` can refer to them.
int sb_inflate_all(unsigned char *out, size_t out_size, size_t known, const unsigned char *in, size_t in_size) {
    inflate_state_t s = {in, in_size, 0, out, out_size, known, 0, 0, 0};
    unsigned last = 0;
    while (!last && !s.failed) {
        last = inflate_bits(&s, 1);
        unsigned type = inflate_bits(&s, 2);
        unsigned char lengths[320] = {0};
        inflate_codes_t literals, distances;
        if (type == 0) {
            s.bits = 0;
            s.bit_count = 0;
            size_t length = inflate_bits(&s, 16);
            inflate_bits(&s, 16); // the same, inverted
            if (s.failed || length > in_size - s.in_at || length > out_size - s.out_at) {
                return 0;
            }
            memcpy(out + s.out_at, in + s.in_at, length);
            s.in_at += length;
            s.out_at += length;
        } else if (type == 1) {
            memset(lengths, 8, 144);
            memset(lengths + 144, 9, 112);
            memset(lengths + 256, 7, 24);
            memset(lengths + 280, 8, 8);
            inflate_make_codes(&literals, lengths, 288);
            memset(lengths, 5, 30);
            inflate_make_codes(&distances, lengths, 30);
            inflate_block(&s, &literals, &distances);
        } else if (type == 2) {
            static const uint8_t order[19] = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15};
            int literal_count = (int)inflate_bits(&s, 5) + 257;
            int distance_count = (int)inflate_bits(&s, 5) + 1;
            int length_count = (int)inflate_bits(&s, 4) + 4;
            for (int i = 0; i < length_count; i++) {
                lengths[order[i]] = (unsigned char)inflate_bits(&s, 3);
            }
            inflate_make_codes(&literals, lengths, 19);
            memset(lengths, 0, 19);
            int all = literal_count + distance_count;
            for (int i = 0; i < all && !s.failed;) {
                int symbol = inflate_symbol(&s, &literals);
                if (symbol < 16) {
                    lengths[i++] = (unsigned char)symbol;
                    continue;
                }
                unsigned char again = 0;
                if (symbol == 16) {
                    if (i == 0) {
                        return 0;
                    }
                    again = lengths[i - 1];
                }
                int times = symbol == 16 ? 3 + (int)inflate_bits(&s, 2)
                    : symbol == 17 ? 3 + (int)inflate_bits(&s, 3) : 11 + (int)inflate_bits(&s, 7);
                if (times > all - i) {
                    return 0;
                }
                memset(lengths + i, again, (size_t)times);
                i += times;
            }
            if (s.failed || literal_count > 286) {
                return 0;
            }
            inflate_make_codes(&literals, lengths, literal_count);
            inflate_make_codes(&distances, lengths + literal_count, distance_count);
            inflate_block(&s, &literals, &distances);
        } else {
            return 0;
        }
    }
    return !s.failed && s.out_at == out_size;
}
