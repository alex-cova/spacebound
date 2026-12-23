package feature;

/** Integer and long bitwise: `&` `|` `^` `~` `<<` `>>` `>>>`. */
final class BitwiseSuite {
    static void run() {
        int a = 0b1010_1100;
        int b = 0b0101_1010;
        System.out.println("bit:i-and " + (a & b));
        System.out.println("bit:i-or " + (a | b));
        System.out.println("bit:i-xor " + (a ^ b));
        System.out.println("bit:i-not " + ~a);
        System.out.println("bit:ishl " + (a << 3));
        System.out.println("bit:ishr " + (-8 >> 1));
        System.out.println("bit:iush " + (-1 >>> 31));
        System.out.println("bit:imix " + ((a & b) ^ (a | b)));

        long x = 0x0F0F_0F0F_0F0F_0F0FL;
        long y = 0xF0F0_F0F0_F0F0_F0F0L;
        System.out.println("bit:l-and " + (x & y));
        System.out.println("bit:l-or " + (x | y));
        System.out.println("bit:l-xor " + (x ^ y));
        System.out.println("bit:l-not " + ~x);
        System.out.println("bit:lshl " + (x << 4));
        System.out.println("bit:lshr " + (-16L >> 2));
        System.out.println("bit:lush " + (-1L >>> 62));
        System.out.println("bit:lmix " + ((x & y) | (x ^ y)));

        byte pb = (byte) 0xF0;
        short ps = (short) 0xFF00;
        char pc = '\u00FF';
        System.out.println("bit:prom " + ((pb & 0xFF) | (ps & 0xFFFF) | pc));
    }
}