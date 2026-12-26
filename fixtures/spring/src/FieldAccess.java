import java.lang.reflect.Field;
import java.lang.reflect.Modifier;

/** Reads and writes fields of every type by reflection. */
public class FieldAccess {
    public static class All {
        public boolean flag = true;
        public byte small = -5;
        public char letter = '\uffee';
        public short number = -300;
        public int count = 1 << 20;
        public long total = 1L << 40;
        public float ratio = 0.5f;
        public double share = -0.25;
        public String text = "text";
        public Object any = 3;
        public int[] row = {1, 2};
        public final int fixed = Integer.parseInt("9");
        public volatile long shared = 11;
        public static int made = 7;
        public static final String NAME = "name".trim();
        public static final int CONSTANT = 12;
        private String hidden = "hidden";
        protected int guarded = 5;
    }

    static class Late {
        static int value = start();
        static int start() { System.out.println("Late starts"); return 42; }
    }

    record Pair(int left, String right) {}

    interface Step { Object run() throws Exception; }

    static void show(String name, Step step) {
        String text;
        try {
            Object o = step.run();
            text = o instanceof int[] ? "array" : o + (o == null ? "" : " " + o.getClass().getSimpleName());
        } catch (Exception e) {
            text = e.toString();
        }
        System.out.println("  " + name + ": " + text);
    }

    static void reads(Field f, Object on) {
        System.out.println(Modifier.toString(f.getModifiers()) + " " + f.getType().getSimpleName() + " " + f.getName());
        show("get", () -> f.getType().isArray() ? ((int[]) f.get(on)).length : f.get(on));
        show("getBoolean", () -> f.getBoolean(on));
        show("getByte", () -> f.getByte(on));
        show("getChar", () -> (int) f.getChar(on));
        show("getShort", () -> f.getShort(on));
        show("getInt", () -> f.getInt(on));
        show("getLong", () -> f.getLong(on));
        show("getFloat", () -> f.getFloat(on));
        show("getDouble", () -> f.getDouble(on));
    }

    static void writes(Field f, Object on) {
        System.out.println("set " + f.getName());
        Object[] values = {true, (byte) 1, 'c', (short) 2, 3, 4L, 5f, 6.0, "seven", null, new int[] {8, 8, 8}};
        for (Object v : values) {
            show(v == null ? "null" : v.getClass().getSimpleName(), () -> { f.set(on, v); return f.getType().isArray() ? "set" : f.get(on); });
        }
        show("setBoolean", () -> { f.setBoolean(on, false); return f.get(on); });
        show("setByte", () -> { f.setByte(on, (byte) -1); return f.get(on); });
        show("setChar", () -> { f.setChar(on, 'z'); return f.get(on); });
        show("setShort", () -> { f.setShort(on, (short) -2); return f.get(on); });
        show("setInt", () -> { f.setInt(on, -3); return f.get(on); });
        show("setLong", () -> { f.setLong(on, -4); return f.get(on); });
        show("setFloat", () -> { f.setFloat(on, 1.25f); return f.get(on); });
        show("setDouble", () -> { f.setDouble(on, 1.75); return f.get(on); });
    }

    public static void main(String[] args) throws Exception {
        All all = new All();
        String[] names = {"flag", "small", "letter", "number", "count", "total", "ratio", "share", "text", "any", "row", "fixed", "shared", "made", "NAME", "CONSTANT"};
        for (String name : names) {
            reads(All.class.getDeclaredField(name), all);
        }
        for (String name : names) {
            writes(All.class.getDeclaredField(name), all);
        }
        Field count = All.class.getField("count");
        show("null object", () -> count.get(null));
        show("wrong object", () -> count.get("text"));
        show("null object set", () -> { count.set(null, 1); return null; });
        show("wrong object set", () -> { count.setInt("text", 1); return null; });
        show("static on anything", () -> All.class.getField("made").get("ignored"));
        Field fixed = All.class.getField("fixed");
        fixed.setAccessible(true);
        show("accessible final", () -> { fixed.set(all, 10); return fixed.get(all) + " " + all.fixed; });
        Field name = All.class.getField("NAME");
        name.setAccessible(true);
        show("accessible static final", () -> { name.set(null, "other"); return name.get(null); });
        Field left = Pair.class.getDeclaredField("left");
        left.setAccessible(true);
        show("record", () -> { left.set(new Pair(1, "a"), 2); return null; });
        Field late = Late.class.getDeclaredField("value");
        System.out.println("found " + late.getName());
        show("late", () -> late.get(null));
        show("own nest", () -> All.class.getDeclaredField("hidden").get(all));
        show("other class", () -> Neighbor.read(All.class.getDeclaredField("hidden"), all));
        show("other class, same package", () -> Neighbor.read(All.class.getDeclaredField("guarded"), all));
        show("missing", () -> All.class.getDeclaredField("missing"));
        show("missing public", () -> All.class.getField("hidden"));
        System.out.println(count + " | " + fixed + " | " + All.class.getDeclaredField("shared") + " | " + count.equals(All.class.getField("count")) + " " + count.hashCode());
    }
}

class Neighbor {
    static Object read(Field f, Object on) throws IllegalAccessException { return f.get(on); }
}
