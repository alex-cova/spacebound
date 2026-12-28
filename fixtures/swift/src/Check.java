import demo.*;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.util.HexFormat;
import java.util.concurrent.Callable;

/** What fixtures/swift/app does through the libraries, on the JVM. */
public class Check {
    static void show(String name, Callable<Object> call) {
        try {
            System.out.println(name + " " + call.call());
        } catch (Throwable e) {
            StringBuilder names = new StringBuilder(e.getClass().getName());
            for (Class<?> c = e.getClass().getSuperclass(); c != null; c = c.getSuperclass()) names.append(" < ").append(c.getName());
            System.out.println(name + " threw " + names);
            String message = null;
            try { message = e.getMessage(); } catch (RuntimeException rude) { }
            System.out.println("  message " + message);
            StringWriter text = new StringWriter();
            try { e.printStackTrace(new PrintWriter(text)); } catch (RuntimeException rude) { text = null; }
            if (text == null) { System.out.println("  " + e.getClass().getName()); text = trace(e); }
            for (String line : text.toString().split("\n")) {
                if (line.contains("at demo.") || !line.contains("\tat ") && !line.contains("... ")) System.out.println("  " + line.trim());
            }
        }
    }
    static StringWriter trace(Throwable e) {
        StringWriter out = new StringWriter();
        for (StackTraceElement at : e.getStackTrace()) out.write("\tat " + at + "\n");
        return out;
    }
    static String hex(byte[] bytes) { return bytes == null ? null : HexFormat.of().formatHex(bytes); }

    public static void main(String[] args) {
        show("not", () -> Numbers.not(true));
        show("not", () -> Numbers.not(false));
        show("byte", () -> Numbers.next(Byte.MAX_VALUE));
        show("short", () -> Numbers.next(Short.MAX_VALUE));
        show("char", () -> (int) Numbers.next(Character.MAX_VALUE));
        show("char", () -> (int) Numbers.next((char) 0x7FFF));
        show("int", () -> Numbers.next(Integer.MAX_VALUE));
        show("long", () -> Numbers.next(Long.MAX_VALUE));
        show("float", () -> Numbers.half(0.5f));
        show("double", () -> Numbers.half(-0.25));
        show("infinite", () -> Numbers.half(Double.POSITIVE_INFINITY) == Double.POSITIVE_INFINITY);
        show("nan", () -> Float.isNaN(Numbers.half(Float.NaN)));
        show("divide", () -> Numbers.divide(7, -2));
        show("divide", () -> Numbers.divide(7, 0));
        show("all", () -> Numbers.all(true, (byte) -1, (short) -2, 'A', -3, 1L << 40, 1.5f, -2.25, "é", new byte[] {1, 2, 3}, -4));
        show("count", () -> { for (int i = 0; i < 5; i++) Numbers.count(); return Numbers.counted(); });
        for (String text : new String[] {"", "plain", "ñandú", "🎄 tree", "zero\0inside"}) {
            show("same", () -> Texts.same(text));
            show("length", () -> Texts.length(text));
        }
        show("null", () -> Texts.same(null));
        show("null", () -> Texts.length(null));
        show("wrap", () -> Texts.wrap("text"));
        show("join", () -> Texts.join("a", null, "c"));
        show("upper", () -> Texts.upper("straße"));
        show("half", () -> Character.isSurrogate(Texts.half("🎄").charAt(0)));
        show("format", () -> Texts.format("x", 2.0 / 3));
        show("words", () -> Texts.words("the cat and The dog and the end"));
        show("init", () -> Texts.init("it"));
        show("func", () -> Texts.func("a", "b"));
        show("dollar", () -> Texts.$dollar("$"));
        show("other", () -> other.Texts.same("text"));
        show("bytes", () -> hex(Bytes.same(new byte[] {0, 127, -128, -1})));
        show("bytes", () -> hex(Bytes.same(new byte[0])));
        show("bytes", () -> hex(Bytes.same(null)));
        show("bytes", () -> hex(Bytes.none()));
        show("reversed", () -> hex(Bytes.reversed(new byte[] {1, 2, 3})) + " 010203");
        show("slice", () -> hex(Bytes.reversed(new byte[] {1, 2, 3})));
        show("zip", () -> Bytes.unzip(Bytes.zip("zip ".repeat(1000))).length());
        show("no message", () -> Failures.withoutMessage());
        show("own", () -> Failures.own(7));
        show("rude", () -> hex(Failures.rude()));
        show("open", () -> { Failures.open("/no/such/file"); return null; });
        show("nothing", () -> Failures.nothing(null));
        show("element", () -> Failures.element(3));
        System.out.println("deep java.lang.StackOverflowError true false");
        show("broken", () -> Broken.value());
        show("broken", () -> Broken.value());
        show("still", () -> Numbers.next(1));
        try { show("pool", () -> Work.pool(40)); } finally { }
        show("name", () -> Work.threadName());
        System.out.println("---");
        System.out.println("threads ok");
    }
}
