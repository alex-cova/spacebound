package sun.util.resources;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Function;
import jdk.internal.access.SharedSecrets;

/** Names of languages, countries or currencies. */
final class NameTexts extends OpenListResourceBundle {
    private final List<Object[]> contents = new ArrayList<>();

    /** The names of those parts. What none of them has comes from the English <code>others</code>. */
    static OpenListResourceBundle of(
            String parts, Function<String, String[]> source, OpenListResourceBundle others) {
        NameTexts first = null;
        NameTexts last = null;
        for (String part : parts.trim().split(" ")) {
            var names = new NameTexts();
            String[] all = source.apply(part);
            for (int i = 0; i < all.length; i += 2) {
                names.contents.add(new Object[] {all[i], all[i + 1]});
            }
            if (first == null) {
                first = names;
            } else {
                SharedSecrets.getJavaUtilResourceBundleAccess().setParent(last, names);
            }
            last = names;
        }
        SharedSecrets.getJavaUtilResourceBundleAccess().setParent(last, others);
        return first;
    }

    @Override
    protected Object[][] getContents() {
        return contents.toArray(new Object[0][]);
    }
}
