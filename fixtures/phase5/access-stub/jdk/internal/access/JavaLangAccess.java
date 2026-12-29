package jdk.internal.access;

public interface JavaLangAccess {
    String uncheckedNewStringWithLatin1Bytes(byte[] bytes);
    void uncheckedPutCharUTF16(byte[] bytes, int offset, int value);
    char uncheckedGetUTF16Char(byte[] bytes, int offset);
    String join(String prefix, String suffix, String delimiter, String[] elements, int size);
}
