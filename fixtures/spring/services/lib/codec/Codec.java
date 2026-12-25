package codec;

/** A service of a library. */
public interface Codec {
    String name();

    String encode(String text);
}
