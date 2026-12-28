import java.nio.ByteBuffer;
import java.nio.CharBuffer;
import java.nio.charset.Charset;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.CharsetEncoder;
import java.nio.charset.CoderResult;
import java.nio.charset.spi.CharsetProvider;
import java.util.Iterator;
import java.util.List;

/** A charset that the program brings itself, found as a service. */
public class OwnCharsets extends CharsetProvider {
    /** Every letter is the next one of the alphabet. */
    static class Shifted extends Charset {
        Shifted() {
            super("x-shifted", new String[] {"shifted"});
        }

        @Override
        public boolean contains(Charset other) {
            return other instanceof Shifted;
        }

        @Override
        public CharsetDecoder newDecoder() {
            return new CharsetDecoder(this, 1, 1) {
                @Override
                protected CoderResult decodeLoop(ByteBuffer in, CharBuffer out) {
                    while (in.hasRemaining()) {
                        if (!out.hasRemaining()) {
                            return CoderResult.OVERFLOW;
                        }
                        out.put((char) (in.get() - 1));
                    }
                    return CoderResult.UNDERFLOW;
                }
            };
        }

        @Override
        public CharsetEncoder newEncoder() {
            return new CharsetEncoder(this, 1, 1) {
                @Override
                protected CoderResult encodeLoop(CharBuffer in, ByteBuffer out) {
                    while (in.hasRemaining()) {
                        if (!out.hasRemaining()) {
                            return CoderResult.OVERFLOW;
                        }
                        out.put((byte) (in.get() + 1));
                    }
                    return CoderResult.UNDERFLOW;
                }
            };
        }
    }

    private static final Charset SHIFTED = new Shifted();

    @Override
    public Iterator<Charset> charsets() {
        return List.of(SHIFTED).iterator();
    }

    @Override
    public Charset charsetForName(String name) {
        // It asks the JDK first, which must not come back here.
        if (Charset.isSupported("x-other-" + name.length())) {
            throw new AssertionError();
        }
        return name.equalsIgnoreCase("x-shifted") || name.equalsIgnoreCase("shifted") ? SHIFTED : null;
    }

    public static void main(String[] args) throws Exception {
        System.out.println(Charset.forName("shifted") + " " + Charset.isSupported("X-Shifted") + " " + Charset.isSupported("x-none"));
        byte[] bytes = "HAL".getBytes("x-shifted");
        System.out.println(new String(bytes, "US-ASCII") + " " + new String(bytes, "shifted"));
        System.out.println(Charset.availableCharsets().containsKey("x-shifted") + " " + Charset.forName("Big5"));
    }
}
