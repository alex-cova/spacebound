package shop;

import codec.Codec;

/** Only a file names it. */
public class Reversing implements Codec {
    static {
        System.out.println("Reversing is ready");
    }

    private final StringBuilder calls = new StringBuilder();

    public Reversing() {
        System.out.println("new Reversing");
    }

    @Override
    public String name() {
        return "reversing" + calls;
    }

    @Override
    public String encode(String text) {
        calls.append('.');
        return new StringBuilder(text).reverse().toString();
    }
}
