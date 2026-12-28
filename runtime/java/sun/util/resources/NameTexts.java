package sun.util.resources;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.ResourceBundle;
import java.util.ResourceBundle.Control;
import jdk.internal.access.SharedSecrets;
import sun.util.cldr.CLDRBaseLocaleDataMetaInfo;

/** Finds the JDK's names of languages, countries and currencies, as its own adapter for CLDR does. */
final class NameTexts {
    private static final Map<Locale, String[]> CHILDREN = new CLDRBaseLocaleDataMetaInfo().parentLocales();

    /** The JDK's class for a locale, or null if it has none. */
    interface Finder {
        Class<?> find(String locale) throws ClassNotFoundException;
    }

    /** The names for a locale. What no class for it has comes from the English <code>others</code>. */
    static OpenListResourceBundle of(Locale locale, Finder finder, OpenListResourceBundle others) {
        LocaleTexts.check(locale);
        try {
            Control control = Control.getControl(Control.FORMAT_DEFAULT);
            ResourceBundle first = null;
            ResourceBundle last = null;
            for (Locale each : withParents(candidates(locale))) {
                Class<?> found = finder.find(each.equals(Locale.ROOT) ? "" : control.toBundleName("", each).substring(1));
                if (found != null) {
                    ResourceBundle bundle = (ResourceBundle) found.getConstructor().newInstance();
                    if (last == null) {
                        first = bundle;
                    } else {
                        SharedSecrets.getJavaUtilResourceBundleAccess().setParent(last, bundle);
                    }
                    last = bundle;
                }
            }
            SharedSecrets.getJavaUtilResourceBundleAccess().setParent(last, others);
            return (OpenListResourceBundle) first;
        } catch (ReflectiveOperationException e) {
            throw new InternalError(e);
        }
    }

    private static List<Locale> candidates(Locale locale) {
        return new ArrayList<>(Control.getControl(Control.FORMAT_DEFAULT).getCandidateLocales("", locale));
    }

    private static List<Locale> withParents(List<Locale> locales) {
        for (int i = 0; i < locales.size(); i++) {
            Locale locale = locales.get(i);
            Locale parent = locale.equals(Locale.ROOT) ? null : parentOf(locale);
            if (parent != null && !parent.equals(locales.get(i + 1))) {
                List<Locale> all = new ArrayList<>(locales.subList(0, i + 1));
                all.addAll(candidates(parent));
                locales = all;
            }
        }
        return locales;
    }

    private static Locale parentOf(Locale locale) {
        String tag = locale.toLanguageTag();
        for (Map.Entry<Locale, String[]> parent : CHILDREN.entrySet()) {
            if (Arrays.binarySearch(parent.getValue(), tag) >= 0) {
                return parent.getKey();
            }
        }
        return null;
    }
}
