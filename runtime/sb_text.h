// Positions in a text. Strings and builders hold UTF-8, but Java counts UTF-16
// units. Where a text has a character outside ASCII, the byte of a unit is not
// known, and counting from the start for each access would make a loop over a
// text take the square of its length. So each thread remembers, for the texts
// that it read last, where every 64th unit starts and the place of the last
// access.

#define TEXT_STEP 64
#define TEXT_INDEXES 8

typedef struct {
    const char *text; // of a String; NULL for a builder
    uint64_t stamp; // the collections so far, or the stamp of the builder
    int32_t units; // how many are indexed, up to the start of a character
    int32_t bytes; // where that character starts
    int32_t last_units; // the last access
    int32_t last_bytes;
    uint32_t *marks; // for each step, twice the byte, plus 1 if inside a pair
    int32_t room;
} text_index_t;

static _Thread_local text_index_t text_indexes[TEXT_INDEXES];
static _Thread_local unsigned text_index_last;
static _Thread_local unsigned text_index_next;

// A collection can move a String, or put another one in its place.
static uint64_t text_collections;
static _Atomic uint64_t builder_stamps;

static void forget_text_places(void) {
    text_collections++;
}

static void free_text_indexes(void) {
    for (int i = 0; i < TEXT_INDEXES; i++) {
        free(text_indexes[i].marks);
        text_indexes[i] = (text_index_t){0};
    }
}

static text_index_t *text_index(const char *text, uint64_t stamp) {
    for (unsigned i = 0; i < TEXT_INDEXES; i++) {
        unsigned at = (text_index_last + i) % TEXT_INDEXES;
        text_index_t *known = &text_indexes[at];
        if (known->text == text && known->stamp == stamp && known->marks) {
            text_index_last = at;
            return known;
        }
    }
    text_index_last = text_index_next;
    text_index_next = (text_index_next + 1) % TEXT_INDEXES;
    text_index_t *index = &text_indexes[text_index_last];
    index->text = text;
    index->stamp = stamp;
    index->units = index->bytes = index->last_units = index->last_bytes = 0;
    return index;
}

static void text_mark(text_index_t *index, int step, uint32_t mark) {
    if (step >= index->room) {
        int room = index->room ? index->room * 2 : 16;
        uint32_t *marks = realloc(index->marks, (size_t)room * sizeof(uint32_t));
        if (!marks) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        index->marks = marks;
        index->room = room;
    }
    index->marks[step] = mark;
}

typedef struct {
    int byte; // where the character starts
    int inside; // the unit is the second one of the character
} text_place_t;

// Where unit `wanted` of the `n` bytes is, which are not all ASCII. The end
// of the text is a place too.
static text_place_t text_place(const char *p, int n, uint64_t stamp, int is_builder, int wanted) {
    int u = 0;
    int b = 0;
    text_index_t *index = NULL;
    if (n > TEXT_STEP) {
        index = text_index(is_builder ? NULL : p, stamp);
        int away = wanted - index->last_units;
        if (away >= 0 && away < TEXT_STEP && index->last_units <= index->units) {
            u = index->last_units;
            b = index->last_bytes;
        } else if (away < 0 && away > -TEXT_STEP / 2) {
            u = index->last_units;
            b = index->last_bytes;
            while (u > wanted && b > 0) {
                do {
                    b--;
                } while (b > 0 && ((unsigned char)p[b] & 0xC0) == 0x80);
                u -= seq_len_at(p + b, n - b) == 4 ? 2 : 1;
            }
        } else if (wanted < index->units) {
            uint32_t mark = index->marks[wanted / TEXT_STEP];
            u = wanted / TEXT_STEP * TEXT_STEP - (int)(mark & 1);
            b = (int)(mark >> 1);
        } else {
            u = index->units;
            b = index->bytes;
        }
    }
    text_place_t place = {n, 0};
    while (b < n) {
        if (index && u >= index->units) {
            // This character is new to the index.
            int width = seq_len_at(p + b, n - b);
            int next = u + (width == 4 ? 2 : 1);
            int step = (u + TEXT_STEP - 1) / TEXT_STEP;
            if (step * TEXT_STEP < next) {
                text_mark(index, step, (uint32_t)b << 1 | (uint32_t)(step * TEXT_STEP - u));
            }
            index->units = next;
            index->bytes = b + width;
        }
        int width = seq_len_at(p + b, n - b);
        int next = u + (width == 4 ? 2 : 1);
        if (wanted < next) {
            place = (text_place_t){b, wanted - u};
            break;
        }
        u = next;
        b += width;
    }
    if (index) {
        index->last_units = u;
        index->last_bytes = b;
    }
    return place;
}

// The stamp of a builder that changes from a character on. The places before
// that one stay known to this thread.
static uint64_t cut_builder(uint64_t stamp, int byte, int units) {
    for (int i = 0; stamp && i < TEXT_INDEXES; i++) {
        text_index_t *index = &text_indexes[i];
        if (index->text || index->stamp != stamp || !index->marks) {
            continue;
        }
        if (index->units > units) {
            index->units = units;
            index->bytes = byte;
        }
        if (index->last_units > units) {
            index->last_units = units;
            index->last_bytes = byte;
        }
        index->stamp = atomic_fetch_add(&builder_stamps, 1) + 1;
        return index->stamp;
    }
    return 0;
}

// The unit at a place. A supplementary character has two.
static int unit_of_place(const char *p, int n, text_place_t place) {
    int width = seq_len_at(p + place.byte, n - place.byte);
    uint32_t cp = decode_seq(p + place.byte, width);
    if (width == 4 && cp >= 0x10000 && cp <= 0x10FFFF) {
        return place.inside ? 0xDC00 + (int)((cp - 0x10000) & 0x3FF) : 0xD800 + (int)((cp - 0x10000) >> 10);
    }
    return cp <= 0xFFFF ? (int)cp : 0xFFFD;
}

static int is_high_half(const char *p) {
    return (unsigned char)p[0] == 0xED && ((unsigned char)p[1] & 0xF0) == 0xA0;
}

static int is_low_half(const char *p) {
    return (unsigned char)p[0] == 0xED && ((unsigned char)p[1] & 0xF0) == 0xB0;
}

// Whether the bytes of a text can be looked for in those of another one: not
// if it has a surrogate, which can be half of a character there.
static int has_plain_bytes(const char *p, int n) {
    for (int i = 0; i < n; i++) {
        unsigned char c = (unsigned char)p[i];
        if (c >= 0xF0 || (c == 0xED && i + 1 < n && (unsigned char)p[i + 1] >= 0xA0)) {
            return 0;
        }
    }
    return 1;
}

// Two texts can meet between the halves of a character, which then becomes
// one sequence, so that equal strings always have equal bytes. Returns the new
// length. Three bytes for each half become four for both.
static int join_halves(char *p, int n) {
    char *end = p + n;
    char *from = p;
    while ((from = memchr(from, 0xED, (size_t)(end - from))) != NULL) {
        if (end - from >= 6 && is_high_half(from) && is_low_half(from + 3)) {
            break;
        }
        from++;
    }
    if (!from) {
        return n;
    }
    char *to = from;
    while (from < end) {
        if (end - from >= 6 && is_high_half(from) && is_low_half(from + 3)) {
            uint32_t high = decode_seq(from, 3) - 0xD800;
            uint32_t low = decode_seq(from + 3, 3) - 0xDC00;
            to += encode_code_point(0x10000 + (high << 10) + low, to);
            from += 6;
        } else {
            *to++ = *from++;
        }
    }
    return (int)(to - p);
}

// The number of bytes at the start that both texts have, up to the start of a
// character.
static int common_start(const char *a, const char *b, int n) {
    int i = 0;
    while (i + 8 <= n && memcmp(a + i, b + i, 8) == 0) {
        i += 8;
    }
    while (i < n && a[i] == b[i]) {
        i++;
    }
    while (i > 0 && i < n && ((unsigned char)a[i] & 0xC0) == 0x80) {
        i--;
    }
    return i;
}
