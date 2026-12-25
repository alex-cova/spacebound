package codec;

import java.util.ArrayList;
import java.util.List;
import java.util.ServiceLoader;

/** Finds the providers of the whole class path. */
public final class Codecs {
    private Codecs() {
    }

    public static List<Codec> all() {
        List<Codec> result = new ArrayList<>();
        ServiceLoader.load(Codec.class).forEach(result::add);
        return result;
    }
}
