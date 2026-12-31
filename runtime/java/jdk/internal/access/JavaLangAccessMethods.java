package jdk.internal.access;

import java.nio.ByteBuffer;
import java.nio.CharBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.nio.charset.MalformedInputException;
import java.nio.charset.StandardCharsets;
import java.nio.charset.UnmappableCharacterException;

/** Methods of <code>JavaLangAccess</code> that need Java code. See the README of these sources. */
final class JavaLangAccessMethods {
    /** From JDK 24 on, what builds the names of descriptors before string concatenation works. */
    static String concat(JavaLangAccess access, String prefix, Object value, String suffix) {
        return prefix.concat(String.valueOf(value)).concat(suffix);
    }

    /**
     * What <code>Files.readString</code> and <code>writeString</code> call, under
     * one name or another. A new decoder or encoder reports bad input.
     */
    static String newStringNoRepl(JavaLangAccess access, byte[] bytes, Charset charset)
            throws CharacterCodingException {
        return uncheckedNewStringOrThrow(access, bytes, charset);
    }

    static byte[] getBytesNoRepl(JavaLangAccess access, String text, Charset charset)
            throws CharacterCodingException {
        return uncheckedGetBytesOrThrow(access, text, charset);
    }

    /** The same in JDK 25. */
    static byte[] uncheckedGetBytesNoRepl(JavaLangAccess access, String text, Charset charset)
            throws CharacterCodingException {
        return uncheckedGetBytesOrThrow(access, text, charset);
    }

    /** The same from JDK 26 on. */
    static byte[] uncheckedGetBytesOrThrow(JavaLangAccess access, String text, Charset charset)
            throws CharacterCodingException {
        ByteBuffer encoded;
        try {
            encoded = charset.newEncoder().encode(CharBuffer.wrap(text));
        } catch (MalformedInputException lone) {
            // The JDK's own encoders of these two call a lone surrogate unmappable.
            if (charset == StandardCharsets.UTF_8 || charset == StandardCharsets.ISO_8859_1) {
                throw new UnmappableCharacterException(lone.getInputLength());
            }
            throw lone;
        }
        byte[] bytes = new byte[encoded.remaining()];
        encoded.get(bytes);
        return bytes;
    }

    /** The same in JDK 25. */
    static String uncheckedNewStringNoRepl(JavaLangAccess access, byte[] bytes, Charset charset)
            throws CharacterCodingException {
        return uncheckedNewStringOrThrow(access, bytes, charset);
    }

    /** The same from JDK 26 on. */
    static String uncheckedNewStringOrThrow(JavaLangAccess access, byte[] bytes, Charset charset)
            throws CharacterCodingException {
        return charset.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
    }

    /** From JDK 26 on. */
    static byte[] getBytesUTF8OrThrow(JavaLangAccess access, String text) throws CharacterCodingException {
        return uncheckedGetBytesOrThrow(access, text, StandardCharsets.UTF_8);
    }
}
