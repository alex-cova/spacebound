package shop;

import codec.Codec;

public class Doubling implements Codec {
    @Override
    public String name() {
        return "doubling";
    }

    @Override
    public String encode(String text) {
        return text + text;
    }
}
