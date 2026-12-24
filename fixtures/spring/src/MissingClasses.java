import java.util.function.Supplier;
import org.optional.Listener;
import org.optional.Widget;

/** Code for an optional library that is absent at run time. */
public class MissingClasses {
    /** Implements an interface that cannot be loaded. */
    static class Ear implements Listener {
        static int heardCount = 5;

        @Override
        public String heard(Widget widget) {
            return "heard";
        }
    }

    static class LoudEar extends Ear {
    }

    static class Widgets {
        static Object create() { return new Widget(); }
        static Object factory(int size) { return Widget.make(size, 7L); }
        static int readStatic() { return Widget.count; }
        static void writeStatic(int value) { Widget.count = value; }
        static Object literal() { return Widget.class; }
        static Object arrayLiteral() { return Widget[].class; }
        static Object array(int size) { return new Widget[size]; }
        static Object grid(int size) { return new Widget[size][size]; }
        static Object cast(Object value) { return (Widget) value; }
        static boolean test(Object value) { return value instanceof Widget; }
        static String call(Object value) { return ((Widget) value).describe("a", 1.5); }
        static String field(Object value) { return ((Widget) value).name; }
        static Object listener() { Listener l = w -> "x"; return l; }
        static Object reference() { Supplier<Object> s = Widget::new; return s.get(); }
    }

    static class Ears {
        static Object ear() { return new Ear(); }
        static Object loudEar() { return new LoudEar(); }
        static int count() { return LoudEar.heardCount; }
    }

    static void attempt(String label, Supplier<Object> action) {
        try {
            System.out.println(label + ": " + action.get());
        } catch (NoClassDefFoundError e) {
            Throwable cause = e.getCause();
            System.out.println(label + ": " + e.getMessage() + " <- "
                + (cause == null ? "no cause" : cause.toString()));
        }
    }

    static int tidied;

    static Object tidy() {
        try {
            return Widgets.create();
        } finally {
            tidied++;
        }
    }

    static boolean present(String name) {
        try {
            Class.forName(name);
            return true;
        } catch (ClassNotFoundException e) {
            return false;
        }
    }

    public static void main(String[] args) {
        System.out.println("present: " + present("org.optional.Widget"));
        attempt("new", () -> Widgets.create());
        attempt("static call", () -> Widgets.factory(2));
        attempt("static read", () -> Widgets.readStatic());
        attempt("static write", () -> { Widgets.writeStatic(4); return "written"; });
        attempt("literal", () -> Widgets.literal());
        attempt("array literal", () -> Widgets.arrayLiteral());
        attempt("array", () -> Widgets.array(2));
        attempt("negative array", () -> Widgets.array(-1));
        attempt("grid", () -> Widgets.grid(2));
        attempt("cast null", () -> Widgets.cast(null));
        attempt("cast", () -> Widgets.cast("text"));
        attempt("instanceof null", () -> Widgets.test(null));
        attempt("instanceof", () -> Widgets.test("text"));
        attempt("call on null", () -> Widgets.call(null));
        attempt("field of null", () -> Widgets.field(null));
        attempt("listener", () -> Widgets.listener());
        attempt("reference", () -> Widgets.reference());
        attempt("ear", () -> Ears.ear());
        attempt("ear again", () -> Ears.ear());
        attempt("loud ear", () -> Ears.loudEar());
        attempt("ear count", () -> Ears.count());
        attempt("finally", () -> tidy());
        System.out.println("tidied: " + tidied);
        Widgets.create();
    }
}
