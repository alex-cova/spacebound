import java.util.Arrays;
import java.util.ListResourceBundle;
import java.util.Locale;
import java.util.MissingResourceException;
import java.util.ResourceBundle;
import java.util.TreeSet;

/** Bundles of texts, in files and in classes. */
public class Bundles {
    public static class Sizes extends ListResourceBundle {
        @Override protected Object[][] getContents() {
            return new Object[][] {{"small", "S"}, {"number", 7}, {"list", new String[] {"a", "b"}}};
        }
    }

    public static class Sizes_fr extends ListResourceBundle {
        @Override protected Object[][] getContents() {
            return new Object[][] {{"small", "petit"}};
        }
    }

    static void show(ResourceBundle bundle) {
        System.out.println(bundle.getBaseBundleName() + " [" + bundle.getLocale() + "] " + bundle.getClass().getSimpleName()
            + " " + new TreeSet<>(bundle.keySet()));
        for (String key : new TreeSet<>(bundle.keySet())) {
            System.out.println("  " + key + "=" + (bundle.getObject(key) instanceof String[] s ? Arrays.toString(s) : bundle.getObject(key)));
        }
    }

    public static void main(String[] args) {
        Locale.setDefault(Locale.ENGLISH);
        show(ResourceBundle.getBundle("words.texts"));
        show(ResourceBundle.getBundle("words.texts", Locale.GERMANY));
        show(ResourceBundle.getBundle("words.texts", Locale.of("de", "CH"), Bundles.class.getClassLoader()));
        show(ResourceBundle.getBundle("words.texts", Locale.JAPAN));
        show(ResourceBundle.getBundle("words.texts", Locale.GERMAN,
            ResourceBundle.Control.getNoFallbackControl(ResourceBundle.Control.FORMAT_PROPERTIES)));
        show(ResourceBundle.getBundle("Bundles$Sizes", Locale.FRANCE));
        show(ResourceBundle.getBundle("Bundles$Sizes", Locale.ITALY));
        ResourceBundle texts = ResourceBundle.getBundle("words.texts", Locale.GERMANY);
        System.out.println(texts == ResourceBundle.getBundle("words.texts", Locale.GERMANY));
        ResourceBundle.clearCache();
        System.out.println(texts == ResourceBundle.getBundle("words.texts", Locale.GERMANY));
        System.out.println(texts.containsKey("bye") + " " + texts.containsKey("none") + " " + texts.getString("hello"));
        try {
            texts.getString("none");
        } catch (MissingResourceException e) {
            System.out.println(e.getMessage() + " " + e.getClassName() + " " + e.getKey());
        }
        try {
            ResourceBundle.getBundle("words.nothing");
        } catch (MissingResourceException e) {
            System.out.println(e.getMessage() + " " + e.getClassName() + " [" + e.getKey() + "]");
        }
    }
}
