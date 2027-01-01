// The methods of java.lang.Math and of the number classes that need no more
// than arithmetic.

#include "internal/common.h"
#include "internal/core.h"
#include <float.h>
#include <limits.h>
#include <math.h>

int spacebound_f2i(unsigned bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    if (!(f > -0x1p31f && f < 0x1p31f)) {
        if (isnan(f)) {
            return 0;
        }
        return f > 0 ? 2147483647 : (-2147483647 - 1);
    }
    return (int)f;
}

long long spacebound_f2l(unsigned bits) {
    float f;
    memcpy(&f, &bits, sizeof(f));
    if (!(f > -0x1p63f && f < 0x1p63f)) {
        if (isnan(f)) {
            return 0;
        }
        return f > 0 ? 9223372036854775807LL : (-9223372036854775807LL - 1);
    }
    return (long long)f;
}

int spacebound_d2i(unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    if (!(d > -0x1p31 && d < 0x1p31)) {
        if (isnan(d)) {
            return 0;
        }
        return d > 0 ? 2147483647 : (-2147483647 - 1);
    }
    return (int)d;
}

long long spacebound_d2l(unsigned long long bits) {
    double d;
    memcpy(&d, &bits, sizeof(d));
    if (!(d > -0x1p63 && d < 0x1p63)) {
        if (isnan(d)) {
            return 0;
        }
        return d > 0 ? 9223372036854775807LL : (-9223372036854775807LL - 1);
    }
    return (long long)d;
}

int spacebound_math_abs_i(int v) {
    return v < 0 ? (int)(0u - (unsigned)v) : v;
}

long long spacebound_math_abs_l(long long v) {
    return v < 0 ? (long long)(0ull - (unsigned long long)v) : v;
}

int spacebound_math_abs_f(unsigned bits) {
    return (int)(bits & 0x7fffffffu);
}

long long spacebound_math_abs_d(unsigned long long bits) {
    return (long long)(bits & 0x7fffffffffffffffull);
}

int spacebound_math_min_i(int a, int b) {
    return a <= b ? a : b;
}

int spacebound_math_max_i(int a, int b) {
    return a >= b ? a : b;
}

long long spacebound_math_min_l(long long a, long long b) {
    return a <= b ? a : b;
}

long long spacebound_math_max_l(long long a, long long b) {
    return a >= b ? a : b;
}

static unsigned long long d_bits(double d) {
    unsigned long long bits;
    memcpy(&bits, &d, sizeof(bits));
    return bits;
}

long long spacebound_math_min_d(unsigned long long ab, unsigned long long bb) {
    double a = sb_bits_d(ab);
    double b = sb_bits_d(bb);
    if (a != a) {
        return (long long)ab;
    }
    if (b != b) {
        return (long long)bb;
    }
    if (a == 0.0 && b == 0.0) {
        return (long long)((ab | bb) & 0x8000000000000000ull ? 0x8000000000000000ull : 0);
    }
    return (long long)d_bits(a <= b ? a : b);
}

long long spacebound_math_max_d(unsigned long long ab, unsigned long long bb) {
    double a = sb_bits_d(ab);
    double b = sb_bits_d(bb);
    if (a != a) {
        return (long long)ab;
    }
    if (b != b) {
        return (long long)bb;
    }
    if (a == 0.0 && b == 0.0) {
        return (long long)((ab & bb) & 0x8000000000000000ull ? 0x8000000000000000ull : 0);
    }
    return (long long)d_bits(a >= b ? a : b);
}

long long spacebound_math_sqrt(unsigned long long bits) {
    return (long long)d_bits(sqrt(sb_bits_d(bits)));
}

long long spacebound_math_round_d(unsigned long long bits) {
    double a = sb_bits_d(bits);
    if (a != a) {
        return 0;
    }
    if (a >= 9223372036854775807.0) {
        return 9223372036854775807LL;
    }
    if (a <= -9223372036854775808.0) {
        return (-9223372036854775807LL - 1);
    }
    // a + 0.5 is not exact for the number below 0.5, nor for large odd ones.
    double below = floor(a);
    return (long long)below + (a - below >= 0.5);
}

long long spacebound_math_pow(unsigned long long ab, unsigned long long bb) {
    double a = sb_bits_d(ab), b = sb_bits_d(bb);
    // C's pow gives 1 for a NaN exponent and for 1 or -1 to an infinite
    // power. Java gives NaN for these (Math.pow).
    if (isnan(b) || (isinf(b) && fabs(a) == 1.0)) {
        return (long long)d_bits((double)NAN);
    }
    return (long long)d_bits(pow(a, b));
}

int spacebound_float_to_int_bits(unsigned bits) {
    if ((bits & 0x7f800000u) == 0x7f800000u && (bits & 0x007fffffu) != 0) {
        return (int)0x7fc00000u;
    }
    return (int)bits;
}

long long spacebound_double_to_long_bits(unsigned long long bits) {
    if ((bits & 0x7ff0000000000000ull) == 0x7ff0000000000000ull
        && (bits & 0x000fffffffffffffull) != 0) {
        return (long long)0x7ff8000000000000ull;
    }
    return (long long)bits;
}

int spacebound_float_is_nan(unsigned bits) {
    return (bits & 0x7f800000u) == 0x7f800000u && (bits & 0x007fffffu) != 0;
}

int spacebound_double_is_nan(unsigned long long bits) {
    return (bits & 0x7ff0000000000000ull) == 0x7ff0000000000000ull
        && (bits & 0x000fffffffffffffull) != 0;
}

int spacebound_double_is_infinite(unsigned long long bits) {
    return (bits & 0x7fffffffffffffffull) == 0x7ff0000000000000ull;
}

long long spacebound_math_unary(unsigned long long bits, int op) {
    double a = sb_bits_d(bits);
    double r = a;
    switch (op) {
    case 1: r = sin(a); break;
    case 2: r = cos(a); break;
    case 3: r = tan(a); break;
    // That of glibc can be off by more than the one unit in the last place that Java allows.
    case 4: r = (double)log10l(a); break;
    case 5: r = exp(a); break;
    case 6: r = cbrt(a); break;
    case 7: r = a > 0 ? 1.0 : (a < 0 ? -1.0 : a); break;
    case 8: r = a * 0.017453292519943295; break;
    case 9: r = a * 57.29577951308232; break;
    case 10: r = asin(a); break;
    case 11: r = acos(a); break;
    case 12: r = atan(a); break;
    case 13: r = sinh(a); break;
    case 14: r = cosh(a); break;
    case 15: r = tanh(a); break;
    default: break;
    }
    return (long long)d_bits(r);
}

long long spacebound_math_binary(unsigned long long ab, unsigned long long bb, int op) {
    double a = sb_bits_d(ab);
    double b = sb_bits_d(bb);
    double r = op == 1 ? hypot(a, b) : atan2(a, b);
    return (long long)d_bits(r);
}

int spacebound_math_round_f(unsigned bits) {
    float a;
    memcpy(&a, &bits, sizeof(a));
    if (a != a) {
        return 0;
    }
    if (a >= 2147483647.0f) {
        return 2147483647;
    }
    if (a <= -2147483648.0f) {
        return -2147483647 - 1;
    }
    float below = floorf(a);
    return (int)below + (a - below >= 0.5f);
}

int spacebound_integer_bitcount(int v) {
    return __builtin_popcount((unsigned)v);
}

// VarHandle.getAndAdd compares the bits of the number.
int32_t spacebound_float_get_and_add(_Atomic int32_t *place, int32_t bits) {
    int32_t old = atomic_load(place);
    for (;;) {
        float sum, more;
        memcpy(&sum, &old, sizeof(sum));
        memcpy(&more, &bits, sizeof(more));
        sum += more;
        int32_t new;
        memcpy(&new, &sum, sizeof(new));
        if (atomic_compare_exchange_weak(place, &old, new)) {
            return old;
        }
    }
}

int64_t spacebound_double_get_and_add(_Atomic int64_t *place, int64_t bits) {
    int64_t old = atomic_load(place);
    for (;;) {
        double sum, more;
        memcpy(&sum, &old, sizeof(sum));
        memcpy(&more, &bits, sizeof(more));
        sum += more;
        int64_t new;
        memcpy(&new, &sum, sizeof(new));
        if (atomic_compare_exchange_weak(place, &old, new)) {
            return old;
        }
    }
}

int spacebound_integer_highest_one(int v) {
    unsigned u = (unsigned)v;
    if (u == 0) {
        return 0;
    }
    u |= u >> 1;
    u |= u >> 2;
    u |= u >> 4;
    u |= u >> 8;
    u |= u >> 16;
    return (int)(u - (u >> 1));
}

int spacebound_integer_signum(int v) {
    return (v >> 31) | (int)((unsigned)(-v) >> 31);
}

int spacebound_integer_compare(int a, int b) {
    return (a > b) - (a < b);
}

int spacebound_double_is_finite(unsigned long long bits) {
    return (bits & 0x7ff0000000000000ull) != 0x7ff0000000000000ull;
}

unsigned spacebound_math_signum_f(unsigned bits) {
    float a;
    memcpy(&a, &bits, sizeof(a));
    float r = a > 0 ? 1.0f : (a < 0 ? -1.0f : a);
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

unsigned long long spacebound_math_copysign(unsigned long long ab, unsigned long long bb) {
    double a = sb_bits_d(ab);
    double b = sb_bits_d(bb);
    return d_bits(copysign(a, b));
}

unsigned long long spacebound_math_scalb(unsigned long long bits, int scale) {
    return d_bits(scalbn(sb_bits_d(bits), scale));
}

int spacebound_math_floor_div_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        return INT_MIN;
    }
    int q = a / b;
    int r = a % b;
    if (r != 0 && ((a < 0) != (b < 0))) {
        q--;
    }
    return q;
}

int spacebound_math_floor_mod_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (b == -1) {
        return 0;
    }
    int r = a % b;
    if (r != 0 && ((a < 0) != (b < 0))) {
        r += b;
    }
    return r;
}

long long spacebound_math_floor_div_l(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == LLONG_MIN && b == -1) {
        return LLONG_MIN;
    }
    long long q = a / b;
    long long r = a % b;
    if (r != 0 && ((a < 0) != (b < 0))) {
        q--;
    }
    return q;
}

long long spacebound_math_floor_mod_l(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (b == -1) {
        return 0;
    }
    long long r = a % b;
    if (r != 0 && ((a < 0) != (b < 0))) {
        r += b;
    }
    return r;
}

int spacebound_math_mul_exact_i(int a, int b) {
    long long r = (long long)a * (long long)b;
    if (r < -2147483647LL - 1 || r > 2147483647LL) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
        return 0;
    }
    return (int)r;
}

int spacebound_double_compare(unsigned long long ab, unsigned long long bb) {
    double a = sb_bits_d(ab);
    double b = sb_bits_d(bb);
    if (a < b) return -1;
    if (a > b) return 1;
    long long abit = (long long)sb_double_to_long_bits(ab);
    long long bbit = (long long)sb_double_to_long_bits(bb);
    return (abit == bbit) ? 0 : (abit < bbit ? -1 : 1);
}

static void throw_overflow(void) {
    spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
}

static void throw_long_overflow(void) {
    spacebound_throw_builtin("java/lang/ArithmeticException", "long overflow");
}

int spacebound_math_add_exact_i(int a, int b) {
    int r;
    if (__builtin_add_overflow(a, b, &r)) {
        throw_overflow();
        return 0;
    }
    return r;
}

long long spacebound_math_add_exact_l(long long a, long long b) {
    long long r;
    if (__builtin_add_overflow(a, b, &r)) {
        throw_long_overflow();
        return 0;
    }
    return r;
}

int spacebound_math_sub_exact_i(int a, int b) {
    int r;
    if (__builtin_sub_overflow(a, b, &r)) {
        throw_overflow();
        return 0;
    }
    return r;
}

long long spacebound_math_sub_exact_l(long long a, long long b) {
    long long r;
    if (__builtin_sub_overflow(a, b, &r)) {
        throw_long_overflow();
        return 0;
    }
    return r;
}

long long spacebound_math_mul_exact_l(long long a, long long b) {
    long long r;
    if (__builtin_mul_overflow(a, b, &r)) {
        throw_long_overflow();
        return 0;
    }
    return r;
}

int spacebound_math_to_int_exact(long long v) {
    if (v < INT_MIN || v > INT_MAX) {
        throw_overflow();
        return 0;
    }
    return (int)v;
}

int spacebound_math_abs_exact_i(int a) {
    if (a == INT_MIN) {
        spacebound_throw_builtin("java/lang/ArithmeticException",
            "Overflow to represent absolute value of Integer.MIN_VALUE");
        return 0;
    }
    return a < 0 ? -a : a;
}

long long spacebound_math_abs_exact_l(long long a) {
    if (a == LLONG_MIN) {
        spacebound_throw_builtin("java/lang/ArithmeticException",
            "Overflow to represent absolute value of Long.MIN_VALUE");
        return 0;
    }
    return a < 0 ? -a : a;
}

int spacebound_math_inc_exact_i(int a) {
    return spacebound_math_add_exact_i(a, 1);
}

long long spacebound_math_inc_exact_l(long long a) {
    return spacebound_math_add_exact_l(a, 1);
}

int spacebound_math_dec_exact_i(int a) {
    return spacebound_math_sub_exact_i(a, 1);
}

long long spacebound_math_dec_exact_l(long long a) {
    return spacebound_math_sub_exact_l(a, 1);
}

int spacebound_math_neg_exact_i(int a) {
    return spacebound_math_sub_exact_i(0, a);
}

long long spacebound_math_neg_exact_l(long long a) {
    return spacebound_math_sub_exact_l(0, a);
}

int spacebound_math_ceil_div_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        return INT_MIN;
    }
    int q = a / b;
    int r = a % b;
    if (r != 0 && ((a < 0) == (b < 0))) {
        q++;
    }
    return q;
}

int spacebound_math_ceil_mod_i(int a, int b) {
    int q = spacebound_math_ceil_div_i(a, b);
    if (spacebound_pending) {
        return 0;
    }
    // Match Java int multiply wrap, including ceilDiv(MIN_VALUE, -1) * -1.
    return (int)((unsigned)a - (unsigned)q * (unsigned)b);
}

int spacebound_math_clamp_lii(long long v, int lo, int hi) {
    if (lo > hi) {
        char buf[64];
        snprintf(buf, sizeof(buf), "%d > %d", lo, hi);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return 0;
    }
    if (v < lo) return lo;
    if (v > hi) return hi;
    return (int)v;
}

unsigned spacebound_math_copysign_f(unsigned ab, unsigned bb) {
    float a, b;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    float r = copysignf(a, b);
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

unsigned long long spacebound_math_rint(unsigned long long bits) {
    return d_bits(nearbyint(sb_bits_d(bits)));
}

unsigned long long spacebound_math_ulp(unsigned long long bits) {
    double a = sb_bits_d(bits);
    if (isnan(a)) {
        return bits;
    }
    if (isinf(a)) {
        return d_bits(INFINITY);
    }
    if (a == 0.0) {
        return d_bits(0x1.0p-1074);
    }
    int exp = ilogb(a);
    if (exp < -1022) {
        exp = -1022;
    }
    return d_bits(scalbn(1.0, exp - 52));
}

int spacebound_math_get_exponent(unsigned long long bits) {
    // Math.getExponent reads the stored exponent field. Subnormals report -1023.
    return (int)((bits >> 52) & 0x7ff) - 1023;
}

unsigned long long spacebound_math_next_up(unsigned long long bits) {
    return d_bits(nextafter(sb_bits_d(bits), INFINITY));
}

unsigned long long spacebound_math_next_down(unsigned long long bits) {
    return d_bits(nextafter(sb_bits_d(bits), -INFINITY));
}

unsigned long long spacebound_math_next_after(unsigned long long bits, unsigned long long dir) {
    return d_bits(nextafter(sb_bits_d(bits), sb_bits_d(dir)));
}

unsigned long long spacebound_math_fma(unsigned long long a, unsigned long long b, unsigned long long c) {
    return d_bits(fma(sb_bits_d(a), sb_bits_d(b), sb_bits_d(c)));
}

unsigned long long spacebound_math_ieee_rem(unsigned long long a, unsigned long long b) {
    return d_bits(remainder(sb_bits_d(a), sb_bits_d(b)));
}

int spacebound_integer_compare_unsigned(int a, int b) {
    unsigned ua = (unsigned)a;
    unsigned ub = (unsigned)b;
    return ua < ub ? -1 : ua > ub ? 1 : 0;
}

int spacebound_integer_reverse(int v) {
    unsigned x = (unsigned)v;
    x = ((x & 0x55555555u) << 1) | ((x >> 1) & 0x55555555u);
    x = ((x & 0x33333333u) << 2) | ((x >> 2) & 0x33333333u);
    x = ((x & 0x0f0f0f0fu) << 4) | ((x >> 4) & 0x0f0f0f0fu);
    x = (x << 24) | ((x & 0xff00u) << 8) | ((x >> 8) & 0xff00u) | (x >> 24);
    return (int)x;
}

int spacebound_integer_reverse_bytes(int v) {
    unsigned x = (unsigned)v;
    x = (x << 24) | ((x & 0xff00u) << 8) | ((x >> 8) & 0xff00u) | (x >> 24);
    return (int)x;
}

int spacebound_integer_rotate_left(int v, int d) {
    unsigned x = (unsigned)v;
    d &= 31;
    return (int)((x << d) | (x >> ((32 - d) & 31)));
}

int spacebound_integer_rotate_right(int v, int d) {
    unsigned x = (unsigned)v;
    d &= 31;
    return (int)((x >> d) | (x << ((32 - d) & 31)));
}

int spacebound_long_compare_unsigned(long long a, long long b) {
    unsigned long long ua = (unsigned long long)a;
    unsigned long long ub = (unsigned long long)b;
    return ua < ub ? -1 : ua > ub ? 1 : 0;
}

int spacebound_long_bitcount(long long v) {
    return __builtin_popcountll((unsigned long long)v);
}

long long spacebound_long_reverse(long long v) {
    unsigned long long x = (unsigned long long)v;
    x = ((x & 0x5555555555555555ull) << 1) | ((x >> 1) & 0x5555555555555555ull);
    x = ((x & 0x3333333333333333ull) << 2) | ((x >> 2) & 0x3333333333333333ull);
    x = ((x & 0x0f0f0f0f0f0f0f0full) << 4) | ((x >> 4) & 0x0f0f0f0f0f0f0f0full);
    x = ((x & 0x00ff00ff00ff00ffull) << 8) | ((x >> 8) & 0x00ff00ff00ff00ffull);
    x = (x << 48) | ((x & 0xffff0000ull) << 16) | ((x >> 16) & 0xffff0000ull) | (x >> 48);
    return (long long)x;
}

int spacebound_float_is_infinite(unsigned bits) {
    return (bits & 0x7fffffffu) == 0x7f800000u;
}

int spacebound_float_is_finite(unsigned bits) {
    return (bits & 0x7f800000u) != 0x7f800000u;
}

int spacebound_long_compare(long long a, long long b) {
    return (a > b) - (a < b);
}

long long spacebound_long_highest_one(long long v) {
    unsigned long long u = (unsigned long long)v;
    if (u == 0) return 0;
    u |= u >> 1;
    u |= u >> 2;
    u |= u >> 4;
    u |= u >> 8;
    u |= u >> 16;
    u |= u >> 32;
    return (long long)(u - (u >> 1));
}

long long spacebound_long_lowest_one(long long v) {
    return v & -v;
}

long long spacebound_long_rotate_left(long long v, int d) {
    unsigned long long u = (unsigned long long)v;
    d &= 63;
    return (long long)((u << d) | (u >> ((64 - d) & 63)));
}

long long spacebound_long_rotate_right(long long v, int d) {
    unsigned long long u = (unsigned long long)v;
    d &= 63;
    return (long long)((u >> d) | (u << ((64 - d) & 63)));
}

long long spacebound_long_reverse_bytes(long long v) {
    return (long long)__builtin_bswap64((unsigned long long)v);
}

int spacebound_long_signum(long long v) {
    return (v > 0) - (v < 0);
}

int spacebound_integer_lowest_one(int v) {
    return v & -v;
}

int spacebound_float_compare(unsigned a, unsigned b) {
    return sb_float_compare_bits(a, b);
}

unsigned spacebound_math_min_f(unsigned ab, unsigned bb) {
    float a, b;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    if (isnan(a)) return ab;
    if (isnan(b)) return bb;
    if (a == 0.0f && b == 0.0f) {
        return ((ab | bb) & 0x80000000u) ? 0x80000000u : 0;
    }
    float r = a <= b ? a : b;
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

unsigned spacebound_math_max_f(unsigned ab, unsigned bb) {
    float a, b;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    if (isnan(a)) return ab;
    if (isnan(b)) return bb;
    if (a == 0.0f && b == 0.0f) {
        return ((ab & bb) & 0x80000000u) ? 0x80000000u : 0;
    }
    float r = a >= b ? a : b;
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

long long spacebound_math_clamp_lll(long long v, long long lo, long long hi) {
    if (lo > hi) {
        char buf[80];
        snprintf(buf, sizeof(buf), "%lld > %lld", lo, hi);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return 0;
    }
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

unsigned long long spacebound_math_clamp_ddd(unsigned long long vb, unsigned long long lob, unsigned long long hib) {
    double value = sb_bits_d(vb);
    double min = sb_bits_d(lob);
    double max = sb_bits_d(hib);
    if (!(min < max)) {
        if (isnan(min)) {
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "min is NaN");
            return 0;
        }
        if (isnan(max)) {
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "max is NaN");
            return 0;
        }
        if (sb_double_compare_bits(lob, hib) > 0) {
            char ab[64], bb[64], msg[140];
            sb_format_fp(ab, sizeof(ab), min, 0);
            sb_format_fp(bb, sizeof(bb), max, 0);
            snprintf(msg, sizeof(msg), "%s > %s", ab, bb);
            spacebound_throw_builtin("java/lang/IllegalArgumentException", msg);
            return 0;
        }
    }
    return (unsigned long long)spacebound_math_min_d(
        hib, (unsigned long long)spacebound_math_max_d(vb, lob));
}

unsigned spacebound_math_clamp_fff(unsigned vb, unsigned lob, unsigned hib) {
    float min, max;
    memcpy(&min, &lob, sizeof(min));
    memcpy(&max, &hib, sizeof(max));
    if (!(min < max)) {
        if (isnan(min)) {
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "min is NaN");
            return 0;
        }
        if (isnan(max)) {
            spacebound_throw_builtin("java/lang/IllegalArgumentException", "max is NaN");
            return 0;
        }
        if (sb_float_compare_bits(lob, hib) > 0) {
            char ab[64], bb[64], msg[140];
            sb_format_fp(ab, sizeof(ab), (double)min, 1);
            sb_format_fp(bb, sizeof(bb), (double)max, 1);
            snprintf(msg, sizeof(msg), "%s > %s", ab, bb);
            spacebound_throw_builtin("java/lang/IllegalArgumentException", msg);
            return 0;
        }
    }
    return spacebound_math_min_f(hib, spacebound_math_max_f(vb, lob));
}

static long long java_div_l(long long a, long long b) {
    if (a == LLONG_MIN && b == -1) {
        return LLONG_MIN;
    }
    return a / b;
}

long long spacebound_math_ceil_div_l(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    long long q = java_div_l(a, b);
    long long r = (a == LLONG_MIN && b == -1) ? 0 : a % b;
    if ((a ^ b) >= 0 && r != 0) {
        q++;
    }
    return q;
}

long long spacebound_math_ceil_mod_l(long long a, long long b) {
    long long q = spacebound_math_ceil_div_l(a, b);
    if (spacebound_pending) {
        return 0;
    }
    return a - q * b;
}

long long spacebound_math_mul_exact_li(long long a, int b) {
    __int128 p = (__int128)a * (__int128)b;
    if (p > LLONG_MAX || p < LLONG_MIN) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "long overflow");
        return 0;
    }
    return (long long)p;
}

long long spacebound_math_mul_full(int a, int b) {
    return (long long)a * (long long)b;
}

long long spacebound_math_mul_high(long long a, long long b) {
    return (long long)(((__int128)a * (__int128)b) >> 64);
}

int spacebound_math_div_exact_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
        return 0;
    }
    return a / b;
}

long long spacebound_math_div_exact_l(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == LLONG_MIN && b == -1) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "long overflow");
        return 0;
    }
    return a / b;
}

int spacebound_math_floor_div_exact_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
        return 0;
    }
    return spacebound_math_floor_div_i(a, b);
}

int spacebound_math_ceil_div_exact_i(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    if (a == INT_MIN && b == -1) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "integer overflow");
        return 0;
    }
    return spacebound_math_ceil_div_i(a, b);
}

unsigned spacebound_math_fma_f(unsigned ab, unsigned bb, unsigned cb) {
    float a, b, c;
    memcpy(&a, &ab, sizeof(a));
    memcpy(&b, &bb, sizeof(b));
    memcpy(&c, &cb, sizeof(c));
    float r = fmaf(a, b, c);
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}

unsigned spacebound_math_ulp_f(unsigned bits) {
    float a;
    memcpy(&a, &bits, sizeof(a));
    if (isnan(a)) return bits;
    if (isinf(a)) {
        float inf = INFINITY;
        unsigned out;
        memcpy(&out, &inf, sizeof(out));
        return out;
    }
    if (a == 0.0f) {
        float tiny = 0x1.0p-149f;
        unsigned out;
        memcpy(&out, &tiny, sizeof(out));
        return out;
    }
    int exp = ilogbf(a);
    if (exp < -126) exp = -126;
    float r = scalbnf(1.0f, exp - 23);
    unsigned out;
    memcpy(&out, &r, sizeof(out));
    return out;
}
