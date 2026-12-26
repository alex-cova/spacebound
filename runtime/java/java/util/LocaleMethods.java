package java.util;

/** Methods of <code>Locale</code> that replace those of the JDK. See the README of these sources. */
final class LocaleMethods {
    /** The JDK reads all properties for the default locale. This reads those that name it. */
    static Locale initDefault() {
        return named("");
    }

    static Locale initDefault(Locale.Category category) {
        return named(category == Locale.Category.DISPLAY ? ".display" : ".format");
    }

    private static Locale named(String category) {
        return Locale.getInstance(property("user.language", category, "en"), property("user.script", category, ""),
                property("user.country", category, ""), property("user.variant", category, ""), null);
    }

    private static String property(String name, String category, String missing) {
        String value = category.isEmpty() ? null : System.getProperty(name + category);
        return value != null ? value : System.getProperty(name, missing);
    }
}
