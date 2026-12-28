package java.lang;

import java.io.UnsupportedEncodingException;
import java.nio.ByteBuffer;
import java.nio.CharBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.CharsetEncoder;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.IllegalCharsetNameException;
import java.nio.charset.UnsupportedCharsetException;
import jdk.internal.util.Preconditions;
import sun.nio.cs.ArrayDecoder;

/**
 * Converts strings for the charsets that the runtime does not know itself. It calls these methods if
 * the program looks for charsets by name. A charset is an object or its name.
 */
final class StringCharsets {
    private StringCharsets() {}

    static byte[] encode(String text, Object charset)
            throws UnsupportedEncodingException, CharacterCodingException {
        CharsetEncoder encoder = find(charset).newEncoder()
                .onMalformedInput(CodingErrorAction.REPLACE)
                .onUnmappableCharacter(CodingErrorAction.REPLACE);
        if (text.isEmpty()) {
            return new byte[0];
        }
        ByteBuffer bytes = encoder.encode(CharBuffer.wrap(text));
        byte[] result = new byte[bytes.remaining()];
        bytes.get(result);
        return result;
    }

    static String decode(byte[] bytes, int from, int count, Object charset)
            throws UnsupportedEncodingException, CharacterCodingException {
        Charset found = find(charset);
        Preconditions.checkFromIndexSize(from, count, bytes.length, Preconditions.SIOOBE_FORMATTER);
        if (count == 0) {
            return "";
        }
        CharsetDecoder decoder = found.newDecoder()
                .onMalformedInput(CodingErrorAction.REPLACE)
                .onUnmappableCharacter(CodingErrorAction.REPLACE);
        if (decoder instanceof ArrayDecoder arrays) {
            char[] text = new char[(int) (count * (double) decoder.maxCharsPerByte())];
            return new String(text, 0, arrays.decode(bytes, from, count, text));
        }
        return decoder.decode(ByteBuffer.wrap(bytes, from, count)).toString();
    }

    private static Charset find(Object charset) throws UnsupportedEncodingException {
        if (charset instanceof Charset found) {
            return found;
        }
        String name = (String) charset;
        try {
            return Charset.forName(name);
        } catch (UnsupportedCharsetException | IllegalCharsetNameException e) {
            throw new UnsupportedEncodingException(name);
        }
    }
}
