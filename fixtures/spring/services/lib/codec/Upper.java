package codec;

/** The library's own provider. */
public class Upper implements Codec {
    @Override
    public String name() {
        return "upper";
    }

    @Override
    public String encode(String text) {
        return text.toUpperCase();
    }
}
