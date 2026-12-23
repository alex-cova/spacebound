public class ReflFields {
    public static class Beans {
        public Beans() {}
        public boolean z = true;
        public byte b = 5;
        public char c = 'A';
        public short s = 7;
        public int i = 42;
        public long j = 10000000000L;
        public float f = 1.5f;
        public double d = 2.25;
        public String str = "hi";
        public static int si = 9;
        public static String ss = "st";
        public final int fin = 77;
        private int priv = 1;
        int pkg = 2;
        protected int prot = 3;
    }
    static Class<?> BEANS = Beans.class;

    static void show(String tag, Object v) {
        System.out.println(tag + "=" + v);
    }

    static void showErr(String tag, Exception e) {
        System.out.println(tag + "=" + e.getClass().getName());
    }

    public static void main(String[] args) throws Exception {
        Beans o = new Beans();
        // primitive gets
        show("z", BEANS.getDeclaredField("z").getBoolean(o));
        show("b", BEANS.getDeclaredField("b").getByte(o));
        show("c", BEANS.getDeclaredField("c").getChar(o));
        show("s", BEANS.getDeclaredField("s").getShort(o));
        show("i", BEANS.getDeclaredField("i").getInt(o));
        show("j", BEANS.getDeclaredField("j").getLong(o));
        show("f", BEANS.getDeclaredField("f").getFloat(o));
        show("d", BEANS.getDeclaredField("d").getDouble(o));
        show("o", BEANS.getDeclaredField("str").get(o));
        show("si", BEANS.getDeclaredField("si").getInt(null));
        show("ss", BEANS.getDeclaredField("ss").get(null));
        // widening sets
        java.lang.reflect.Field fi = BEANS.getDeclaredField("i");
        fi.setInt(o, 1);
        fi.set(o, Byte.valueOf((byte) 2));
        show("iWiden", fi.getInt(o));
        java.lang.reflect.Field fd = BEANS.getDeclaredField("d");
        fd.set(o, Integer.valueOf(3));
        show("dWiden", fd.getDouble(o));
        java.lang.reflect.Field fs = BEANS.getDeclaredField("str");
        fs.set(o, "yo");
        show("strSet", fs.get(o));
        try {
            fi.set(o, "nope");
            show("badSet", "NO-THROW");
        } catch (Exception e) {
            showErr("badSet", e);
        }
        try {
            BEANS.getDeclaredField("i").getInt(null);
            show("nullGet", "NO-THROW");
        } catch (Exception e) {
            showErr("nullGet", e);
        }
        // access: nestmates (same file) pass private without override
        try {
            BEANS.getDeclaredField("priv").getInt(o);
            show("privGet", "NO-THROW");
        } catch (Exception e) {
            showErr("privGet", e);
        }
        java.lang.reflect.Field fp = BEANS.getDeclaredField("priv");
        fp.setAccessible(true);
        show("privAccess", fp.getInt(o));
        show("pkgGet", BEANS.getDeclaredField("pkg").getInt(o));
        show("protGet", BEANS.getDeclaredField("prot").getInt(o));
        // lookup + metadata
        show("fields", BEANS.getFields().length);
        show("dfields", BEANS.getDeclaredFields().length);
        java.lang.reflect.Field m = BEANS.getField("i");
        show("mName", m.getName());
        show("mType", m.getType().getName());
        show("mMods", m.getModifiers());
        show("mDecl", m.getDeclaringClass().getName());
        show("mSynth", m.isSynthetic());
        show("mEnum", m.isEnumConstant());
        try {
            BEANS.getDeclaredField("missing");
            show("missing", "NO-THROW");
        } catch (Exception e) {
            showErr("missing", e);
        }
    }
}
