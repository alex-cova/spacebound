// Integer arithmetic: overflow, shifts, narrowing, division, bit helpers, parsing,
// char arithmetic, compound-assignment narrowing, small arrays, ternary typing.
// Values go through volatile fields (ri/rl) so neither javac nor LLVM can fold them;
// the same expressions on plain locals are the "constant" path for -O2 folding.
public class PrimInt {
    static volatile int VI;
    static volatile long VL;
    static int ri(int x) { VI = x; return VI; }
    static long rl(long x) { VL = x; return VL; }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }

    public static void main(String[] args) {
        int max = Integer.MAX_VALUE, min = Integer.MIN_VALUE;
        long lmax = Long.MAX_VALUE, lmin = Long.MIN_VALUE;
        p("int max+1", max + 1);
        p("int min-1", min - 1);
        p("int max*2", max * 2);
        p("int rt max+1", ri(max) + 1);
        p("int max*max", ri(max) * ri(max));
        p("neg min", -min);
        p("neg rt min", -ri(min));
        p("long max+1", lmax + 1);
        p("long rt max+1", rl(lmax) + 1);
        p("long min*-1", rl(lmin) * -1);
        p("long mul overflow", rl(0x123456789ABCDEFL) * rl(0xFEDCBA987654321L));
        p("max+1>max", ri(max) + 1 > ri(max));
        int x = ri(max);
        p("x+1>x", x + 1 > x);
        long y = rl(lmax);
        p("y+1>y", y + 1 > y);
        p("x*2/2", x * 2 / 2);
        p("(x+x)>>1", (x + x) >> 1);

        int[] counts = {0, 1, 31, 32, 33, -1, -31, -32, 63, 64, 65, min, max};
        for (int c : counts) {
            int v = ri(0x80000001);
            long lv = rl(0x8000000000000001L);
            int cc = ri(c);
            p("shl " + c, (v << cc) + " " + (v >> cc) + " " + (v >>> cc));
            p("lshl " + c, (lv << cc) + " " + (lv >> cc) + " " + (lv >>> cc));
            long lcc = rl(c);
            p("shl by long " + c, (v << lcc) + " " + (lv << lcc) + " " + (lv >>> lcc));
        }
        int one = 1;
        p("1<<32", one << 32);
        p("1<<33", one << 33);
        p("1<<-1", one << -1);
        long lone = 1;
        p("1L<<64", lone << 64);
        p("1L<<65", lone << 65);
        p("1L<<-1", lone << -1);
        int m1 = -1;
        p("m1>>>28", m1 >>> 28);
        p("m1>>>32", m1 >>> 32);
        p("m1>>33", m1 >> 33);
        long ml1 = -1;
        p("ml1>>>60", ml1 >>> 60);
        p("ml1>>>64", ml1 >>> 64);
        long lc = 33;
        p("int<<long33", one << lc);

        int[] ivals = {0, 127, 128, 255, 256, -129, 32767, 32768, 65535, 65536, -1, 0x12345678, min, max};
        for (int iv : ivals) {
            int r = ri(iv);
            p("narrow " + iv, (byte) r + " " + (short) r + " " + (int) (char) r + " " + (long) r + " " + (float) r + " " + (double) r);
            p("narrow const " + iv, (byte) iv + " " + (short) iv + " " + (int) (char) iv);
        }
        long[] lvals = {0, 0xFFFFFFFFL, 0x100000000L, 0x80000000L, -1L, lmin, lmax, 0x123456789ABCDEFL};
        for (long lv : lvals) {
            long r = rl(lv);
            p("lnarrow " + lv, (int) r + " " + (byte) r + " " + (short) r + " " + (int) (char) r + " " + (float) r + " " + (double) r);
        }

        p("min/-1", ri(min) / ri(-1));
        p("min%-1", ri(min) % ri(-1));
        p("lmin/-1", rl(lmin) / rl(-1));
        p("lmin%-1", rl(lmin) % rl(-1));
        int mm = min, neg1 = -1;
        p("min/-1 local", mm / neg1);
        p("min%-1 local", mm % neg1);
        long lmm = lmin, lneg1 = -1;
        p("lmin/-1 local", lmm / lneg1);
        p("lmin%-1 local", lmm % lneg1);
        p("x/-1 const", ri(min) / -1);
        p("x%-1 const", ri(min) % -1);
        p("lx/-1 const", rl(lmin) / -1L);
        p("lx%-1 const", rl(lmin) % -1L);
        p("7/-2", ri(7) / ri(-2));
        p("7%-2", ri(7) % ri(-2));
        p("-7/2", ri(-7) / 2);
        p("-7%2", ri(-7) % 2);
        p("-7/4 const", ri(-7) / 4);
        p("-7%8 const", ri(-7) % 8);
        p("-7>>2 vs /4", (ri(-7) >> 2) + " " + (ri(-7) / 4));
        p("-7L/2", rl(-7) / 2);
        p("-7L%2", rl(-7) % 2);
        p("-7L%-2", rl(-7) % -2L);
        p("min/3", ri(min) / 3);
        p("max/7", ri(max) / 7);
        p("lmin/3", rl(lmin) / 3);
        try { p("1/0", ri(1) / ri(0)); } catch (ArithmeticException e) { p("1/0 exc", e); }
        try { p("1%0", ri(1) % ri(0)); } catch (ArithmeticException e) { p("1%0 exc", e); }
        try { p("1L/0", rl(1) / rl(0)); } catch (ArithmeticException e) { p("1L/0 exc", e); }
        try { p("1L%0", rl(1) % rl(0)); } catch (ArithmeticException e) { p("1L%0 exc", e); }
        int z = 0;
        try { p("5/z", 5 / z); } catch (ArithmeticException e) { p("5/z exc", e.getMessage()); }
        try { p("0/z", z / z); } catch (ArithmeticException e) { p("0/z exc", e.getMessage()); }
        try { Math.addExact(ri(max), 1); } catch (ArithmeticException e) { p("addExact", e.getMessage()); }
        try { Math.multiplyExact(rl(lmax), 2L); } catch (ArithmeticException e) { p("mulExactL", e.getMessage()); }
        try { Math.toIntExact(rl(lmax)); } catch (ArithmeticException e) { p("toIntExact", e.getMessage()); }
        try { Math.negateExact(ri(min)); } catch (ArithmeticException e) { p("negateExact", e.getMessage()); }
        try { Math.incrementExact(rl(lmax)); } catch (ArithmeticException e) { p("incrementExact", e.getMessage()); }
        p("abs min", Math.abs(ri(min)));
        p("abs lmin", Math.abs(rl(lmin)));
        p("abs local min", Math.abs(mm));
        try { Math.absExact(ri(min)); } catch (ArithmeticException e) { p("absExact", e.getMessage()); }
        p("floorDiv", Math.floorDiv(ri(-7), 2));
        p("floorMod", Math.floorMod(ri(-7), 2));
        p("floorMod2", Math.floorMod(ri(7), -2));
        p("floorDiv min -1", Math.floorDiv(ri(min), -1));
        p("ceilDiv", Math.ceilDiv(ri(7), 2));
        p("clamp", Math.clamp(rl(5000000000L), -5, 7));
        p("bitCount", Integer.bitCount(ri(0xF0F0)) + " " + Long.bitCount(rl(-1)));
        p("nlz", Integer.numberOfLeadingZeros(ri(0)) + " " + Integer.numberOfLeadingZeros(ri(1)) + " " + Long.numberOfLeadingZeros(rl(1)));
        p("ntz", Integer.numberOfTrailingZeros(ri(0)) + " " + Long.numberOfTrailingZeros(rl(lmin)));
        p("reverse", Integer.reverse(ri(1)) + " " + Long.reverse(rl(1)));
        p("reverseBytes", Integer.reverseBytes(ri(0x01020304)) + " " + Short.reverseBytes((short) ri(0x0102)) + " " + Character.reverseBytes((char) ri(0x0102)));
        p("rotl", Integer.rotateLeft(ri(0x80000001), 33) + " " + Long.rotateRight(rl(1), -1));
        p("highestOneBit", Integer.highestOneBit(ri(-5)) + " " + Long.lowestOneBit(rl(lmin)));
        p("toBinary", Integer.toBinaryString(ri(-8)));
        p("toHex", Long.toHexString(rl(-255)) + " " + Integer.toHexString(ri(255)));
        p("toOctal", Integer.toOctalString(ri(-1)));
        p("toString radix", Integer.toString(ri(-255), 16) + " " + Long.toString(rl(lmin), 36) + " " + Integer.toString(ri(10), 99));
        p("unsigned", Integer.toUnsignedString(ri(-1)) + " " + Long.toUnsignedString(rl(-1)) + " " + Integer.toUnsignedLong(ri(-1)));
        p("divideUnsigned", Integer.divideUnsigned(ri(-1), ri(3)) + " " + Long.remainderUnsigned(rl(-1), rl(7)) + " " + Long.divideUnsigned(rl(-1), rl(10)));
        p("compareUnsigned", Integer.compareUnsigned(ri(-1), ri(1)) + " " + Long.compareUnsigned(rl(1), rl(-1)));
        p("signum", Long.signum(rl(lmin)) + " " + Integer.signum(ri(0)));
        p("compare", Integer.compare(ri(min), ri(max)) + " " + Long.compare(rl(5), rl(5)) + " " + Character.compare('b', 'a') + " " + Byte.compare((byte) -1, (byte) 1));
        p("hashCode", Long.hashCode(rl(lmin)) + " " + Long.hashCode(rl(-1)) + " " + Boolean.hashCode(true) + " " + Character.hashCode('a') + " " + Short.hashCode((short) -1));
        p("parse", Integer.parseInt("-2147483648") + " " + Integer.parseInt("+7") + " " + Integer.parseInt("-FF", 16) + " " + Long.parseLong("9223372036854775807"));
        p("parseUnsigned", Integer.parseUnsignedInt("4294967295") + " " + Long.parseUnsignedLong("18446744073709551615"));
        p("valueOf radix", Integer.valueOf("zz", 36) + " " + Short.parseShort("-32768") + " " + Byte.parseByte("7f", 16));
        String[] bad = {"2147483648", "", "abc", "-", "1_000", " 1", "1 ", "+-1", "0x10", null};
        for (String s : bad) {
            try { p("parse " + s, Integer.parseInt(s)); } catch (NumberFormatException e) { p("NFE " + s, e.getMessage()); }
        }
        try { Integer.parseInt("12", 37); } catch (NumberFormatException e) { p("NFE radix", e.getMessage()); }
        try { Long.parseLong("9223372036854775808"); } catch (NumberFormatException e) { p("NFE long", e.getMessage()); }
        try { Byte.parseByte("128"); } catch (NumberFormatException e) { p("NFE byte", e.getMessage()); }
        try { Integer.parseUnsignedInt("-1"); } catch (NumberFormatException e) { p("NFE unsigned", e.getMessage()); }
        p("decode", Integer.decode("0x1F") + " " + Integer.decode("-010") + " " + Integer.decode("#ff") + " " + Long.decode("-0X8000000000000000"));
        p("min str", String.valueOf(min) + " " + Long.toString(lmin) + " " + Integer.toString(min) + " " + Short.MIN_VALUE + " " + Byte.MIN_VALUE);

        char c = 'A';
        c += 1;
        p("char+=", c);
        c++;
        p("char++", c);
        char cmax = Character.MAX_VALUE;
        cmax++;
        p("char overflow", (int) cmax);
        char cmin = 0;
        cmin--;
        p("char underflow", (int) cmin);
        p("char+int", 'a' + 1);
        p("(char)('a'+1)", (char) ('a' + 1));
        char cc = (char) ri('x');
        p("cc*2", cc * 2);
        p("cc compare", cc < 'y');
        p("char minus", cc - 'z');
        p("char shift", cc << 20);
        p("(char)-1 sign", (int) (char) ri(-1) + " " + (short) (char) ri(-1));
        p("Character.getNumericValue", Character.getNumericValue('Z') + " " + Character.digit('f', 16) + " " + Character.forDigit(11, 16));
        p("Character tests", Character.isLetter('é') + " " + Character.isDigit('٣') + " " + Character.isWhitespace('\u00a0') + " " + Character.isSpaceChar('\u00a0') + " " + Character.toUpperCase('ß') + " " + Character.toChars(0x1F600).length + " " + Character.isJavaIdentifierStart('$'));

        byte b = 10;
        b += 1000;
        p("b+=1000", b);
        short s = 1;
        s *= 40000;
        p("s*=40000", s);
        byte bb = 127;
        bb++;
        p("b++ overflow", bb);
        int ii = 5;
        ii += 3.7;
        p("i+=3.7", ii);
        ii -= -0.5;
        p("i-=-0.5", ii);
        long ll = 1;
        ll *= 1.5e19;
        p("l*=1.5e19", ll);
        char ch = 'a';
        ch *= 1000;
        p("ch*=1000", (int) ch);
        int sh = 1;
        sh <<= 33L;
        p("sh<<=33L", sh);
        byte sb2 = -128;
        sb2 >>>= 1;
        p("byte>>>=1", sb2);
        short ss2 = -1;
        ss2 >>>= 10;
        p("short>>>=10", ss2);
        int div = 7;
        div /= 2.0;
        p("int/=2.0", div);
        float fc = 0.1f;
        fc += 0.2;
        p("float+=double", fc);

        boolean[] ba = new boolean[3];
        ba[1] = true;
        p("bool arr", ba[0] + " " + ba[1] + " " + ba.length);
        ba[2] ^= true;
        ba[1] &= false;
        p("bool ops", ba[2] + " " + ba[1]);
        byte[] bya = new byte[2];
        bya[0] = (byte) 200;
        bya[1] = (byte) ri(-129);
        p("byte arr", bya[0] + " " + bya[1]);
        bya[0] += 100;
        p("byte arr +=", bya[0]);
        bya[1]++;
        p("byte arr ++", bya[1]);
        short[] sa = new short[2];
        sa[0] = (short) 70000;
        sa[1] = (short) ri(-32769);
        p("short arr", sa[0] + " " + sa[1]);
        sa[0] -= 10000;
        p("short arr -=", sa[0]);
        char[] ca = new char[2];
        ca[0] = (char) -1;
        ca[1] = (char) ri(65536);
        p("char arr", (int) ca[0] + " " + (int) ca[1]);
        ca[0]++;
        p("char arr ++", (int) ca[0]);
        int sum = 0;
        for (byte v : new byte[]{(byte) 0xFF, (byte) 0x80, 0x7F}) sum += v;
        p("byte sum", sum);
        p("byte&0xff", bya[0] & 0xFF);
        long[] la = {lmax};
        la[0] += 1;
        p("long arr +=", la[0]);

        Object o1 = true ? 1 : 2.0;
        p("ternary int:double", o1);
        Object o2 = ri(1) == 1 ? Integer.valueOf(1) : Double.valueOf(2);
        p("ternary boxed", o2);
        Object o3 = ri(1) == 1 ? 'a' : 0;
        p("ternary char:int const", o3);
        int iv1 = ri(98);
        Object o4 = ri(1) == 1 ? 'a' : iv1;
        p("ternary char:int var", o4);
        Object o5 = ri(1) == 1 ? (Integer) null : "s";
        p("ternary null", o5);
        try {
            Integer ni = null;
            int r = ri(1) == 1 ? ni : 0;
            p("ternary unbox", r);
        } catch (NullPointerException e) {
            p("ternary unbox NPE", e.getMessage());
        }
        Object o6 = ri(1) == 1 ? (byte) 1 : (short) 2;
        p("ternary byte:short", o6 + " " + o6.getClass().getSimpleName());
        long lt = ri(1) == 1 ? 1 : 2L;
        p("ternary long", lt);
        Object o8 = ri(1) == 1 ? (byte) 1 : 'c';
        p("o8 byte:char", o8 + " " + o8.getClass().getSimpleName());
        Object o9 = ri(1) == 1 ? (byte) 1 : 127;
        p("o9 byte:127", o9.getClass().getSimpleName());
        Object o10 = ri(1) == 1 ? (byte) 1 : 128;
        p("o10 byte:128", o10.getClass().getSimpleName());
        Integer bi = 5;
        Object o11 = ri(1) == 1 ? bi : 2.5;
        p("o11 Integer:double", o11);
        Object o12 = ri(0) == 1 ? 1L : 'x';
        p("o12 long:char", o12 + " " + o12.getClass().getSimpleName());
    }
}
