package com.sun.crypto.provider;

/** JDK 26's class, for the compiler only. See scripts/build-runtime-classes.sh. */
final class AES_Crypt extends SymmetricCipher {
    @Override
    int getBlockSize() {
        return 16;
    }

    @Override
    void init(boolean decrypting, String algorithm, byte[] key) {}

    @Override
    void encryptBlock(byte[] plain, int from, byte[] cipher, int to) {}

    @Override
    void decryptBlock(byte[] cipher, int from, byte[] plain, int to) {}
}
