import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.util.List;

/** v9 `Class` rows: 3-arg forName, flags, toString, asSubclass, getDeclaredAnnotation. */
public class ClsProbe {
    @Retention(RetentionPolicy.RUNTIME)
    public @interface Tag {
        String value();
    }

    public enum Color { RED, GREEN }

    @Tag("probe")
    public static class Tagged {
        @Tag("method")
        public void run() {}
    }

    static void show(String tag, Object v) {
        System.out.println(tag + "=" + v);
    }

    public static void main(String[] args) throws Exception {
        ClassLoader loader = ClsProbe.class.getClassLoader();
        show("forName3", Class.forName("java.lang.String", true, loader).getName());
        System.out.println("isEnum=" + Color.class.isEnum() + "," + Tagged.class.isEnum());
        System.out.println("isSynthetic=" + Tagged.class.isSynthetic());
        System.out.println(String.class.toString() + "|" + int.class.toString() + "|"
            + List.class.toString() + "|" + int[].class.toString());
        show("asSubclass", Integer.class.asSubclass(Number.class).getName());
        try {
            show("asSubclass-fail", String.class.asSubclass(Integer.class).getName());
        } catch (ClassCastException e) {
            show("asSubclass-fail", e.getMessage());
        }
        show("declAnno", Tagged.class.getDeclaredAnnotation(Tag.class).value());
        show("declAnno-method",
            Tagged.class.getDeclaredMethod("run").getDeclaredAnnotation(Tag.class).value());
    }
}
