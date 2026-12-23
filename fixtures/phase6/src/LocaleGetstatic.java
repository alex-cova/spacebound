import java.util.Locale;
import java.util.Locale.Category;

public final class LocaleGetstatic {
    public static void main(String[] args) {
        Locale us = Locale.US;
        System.out.println(us.getCountry());
        System.out.println(Locale.ENGLISH.getLanguage());
        System.out.println(Locale.US.toString());
        System.out.println(Locale.ROOT.toString());
        System.out.println(us == Locale.US ? "locale-singleton" : "diff");
        System.out.println(Locale.getDefault() == Locale.getDefault() ? "default-stable" : "bad");
        System.out.println(Category.DISPLAY == Category.DISPLAY ? "category-singleton" : "bad");
        System.out.println(Category.FORMAT.ordinal());
    }
}