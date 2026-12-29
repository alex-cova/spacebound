package com.sun.crypto.provider;

import jdk.internal.misc.Unsafe;

/**
 * Methods of <code>CounterMode</code> that replace those of the JDK. The JVM runs
 * this loop with instructions of the processor, and so does the runtime.
 */
final class CounterModeMethods {
    private static final Unsafe UNSAFE = Unsafe.getUnsafe();
    private static final long CIPHER = UNSAFE.objectFieldOffset(FeedbackCipher.class, "embeddedCipher");
    private static final long ENCRYPTED = UNSAFE.objectFieldOffset(CounterMode.class, "encryptedCounter");
    private static final long USED = UNSAFE.objectFieldOffset(CounterMode.class, "used");
    private static final long SCHEDULE = UNSAFE.objectFieldOffset(AESCrypt.class, "K");
    /** Four for each round. */
    private static final long LIMIT = UNSAFE.objectFieldOffset(AESCrypt.class, "limit");

    static int implCrypt(CounterMode mode, byte[] in, int from, int length, byte[] out, int to) {
        SymmetricCipher cipher = (SymmetricCipher) UNSAFE.getReference(mode, CIPHER);
        byte[] encrypted = (byte[]) UNSAFE.getReference(mode, ENCRYPTED);
        int used = UNSAFE.getInt(mode, USED);
        if (cipher instanceof AESCrypt) {
            used = aes((int[]) UNSAFE.getReference(cipher, SCHEDULE), UNSAFE.getInt(cipher, LIMIT) / 4,
                    mode.counter, encrypted, used, in, from, length, out, to);
        } else {
            int size = cipher.getBlockSize();
            for (int i = 0; i < length; i++) {
                if (used >= size) {
                    cipher.encryptBlock(mode.counter, 0, encrypted, 0);
                    for (int j = size - 1; j >= 0 && ++mode.counter[j] == 0; j--) {
                    }
                    used = 0;
                }
                out[to + i] = (byte) (in[from + i] ^ encrypted[used++]);
            }
        }
        UNSAFE.putInt(mode, USED, used);
        return length;
    }

    private static native int aes(int[] schedule, int rounds, byte[] counter, byte[] encrypted, int used,
            byte[] in, int from, int length, byte[] out, int to);
}
