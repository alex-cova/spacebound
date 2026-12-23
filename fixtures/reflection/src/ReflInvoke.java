
class Helper {
    private Helper() {}
    private int hid(int x) { return x + 1; }
    public int pub(int x) { return x + 2; }
    protected int protH(int x) { return x + 4; }
    int pkgH(int x) { return x + 5; }
}

class Sub3 extends pkg.Helper2 {
    Sub3() { super(); }
    static void run() throws Exception {
        Sub3 s = new Sub3();
        Class<?> h2 = pkg.Helper2.class;
        java.lang.reflect.Method mWho = h2.getDeclaredMethod("who", String.class);
        System.out.println("subProt=" + mWho.invoke(s, "zed"));
        java.lang.reflect.Field fProt = h2.getDeclaredField("protF");
        System.out.println("subProtF=" + fProt.getInt(s));
        pkg.Helper2 plain = new pkg.Helper2();
        try {
            System.out.println("narrowRecv=" + mWho.invoke(plain, "zed"));
        } catch (Exception e) {
            System.out.println("narrowRecv=" + e.getClass().getName());
        }
        try {
            System.out.println("narrowRecvF=" + fProt.getInt(plain));
        } catch (Exception e) {
            System.out.println("narrowRecvF=" + e.getClass().getName());
        }
    }
}
public class ReflInvoke {
    static Class<?> SUB3 = Sub3.class;
    static Class<?> CALC = Calc.class;
    static Class<?> ABS = AbsBase.class;
    static Class<?> SUB = SubImpl.class;
    static Class<?> COLOR = Color.class;

    static void show(String tag, Object v) {
        System.out.println(tag + "=" + v);
    }

    static void showErr(String tag, Exception e) {
        System.out.println(tag + "=" + e.getClass().getName());
    }
    static String typeNames(Class<?>[] cs) {
        if (cs.length == 0) {
            return "empty";
        }
        String r = "";
        for (int i = 0; i < cs.length; i++) {
            if (i > 0) {
                r = r + ",";
            }
            r = r + cs[i].getName();
        }
        return r;
    }
    static void showStarts(String tag, Exception e, String prefix) {
        String msg = e.getMessage();
        System.out.println(tag + "=" + (msg != null && msg.startsWith(prefix)));
    }

    public static void main(String[] args) throws Exception {
        // 1. constructors
        java.lang.reflect.Constructor<?> c0 = CALC.getDeclaredConstructor();
        Calc dflt = (Calc) c0.newInstance();
        show("ctor0", dflt.add(1, 2));
        java.lang.reflect.Constructor<?> c1 = CALC.getDeclaredConstructor(int.class);
        Calc withBase = (Calc) c1.newInstance(Integer.valueOf(100));
        show("ctor1", withBase.add(1, 2));
        java.lang.reflect.Constructor<?> cPriv =
            CALC.getDeclaredConstructor(String.class);
        try {
            cPriv.newInstance("hello");
            show("ctorPrivNoAccess", "NO-THROW");
        } catch (Exception e) {
            showErr("ctorPrivNoAccess", e);
        }
        cPriv.setAccessible(true);
        Calc fromPriv = (Calc) cPriv.newInstance("hello");
        show("ctorPrivAccess", fromPriv.add(0, 0));

        // 2. overload resolution
        java.lang.reflect.Method mAddII = CALC.getMethod("add", int.class, int.class);
        show("addII", mAddII.invoke(dflt, Integer.valueOf(3), Integer.valueOf(4)));
        java.lang.reflect.Method mAddDD =
            CALC.getMethod("add", double.class, double.class);
        show("addDD", mAddDD.invoke(dflt, Double.valueOf(0.5), Double.valueOf(0.25)));

        // 3. static invoke, null receiver
        java.lang.reflect.Method mGreet = CALC.getMethod("greet", String.class);
        show("greet", mGreet.invoke(null, "bob"));

        // 4. private without/with access
        java.lang.reflect.Method mSecret =
            CALC.getDeclaredMethod("secret", int.class);
        try {
            mSecret.invoke(dflt, Integer.valueOf(21));
            show("secretNoAccess", "NO-THROW");
        } catch (Exception e) {
            showErr("secretNoAccess", e);
        }
        mSecret.setAccessible(true);
        show("secretAccess", mSecret.invoke(dflt, Integer.valueOf(21)));

        // 5. varargs
        java.lang.reflect.Method mCount = CALC.getMethod("count", int[].class);
        show("countEmpty", mCount.invoke(null, (Object) new int[0]));
        try {
            mCount.invoke(null, Integer.valueOf(1), Integer.valueOf(2), Integer.valueOf(3));
            show("countSpread", "NO-THROW");
        } catch (Exception e) {
            showErr("countSpread", e);
        }
        show("countArr", mCount.invoke(null, new int[]{4, 5}));
        try {
            mCount.invoke(null, Integer.valueOf(5));
            show("single", "NO-THROW");
        } catch (Exception e) {
            showErr("single", e);
        }
        try {
            mCount.invoke(null, (Object) null);
            show("nullArr", "NO-THROW");
        } catch (Exception e) {
            showErr("nullArr", e);
            show("nullArrCause", e.getCause() == null ? "null" : e.getCause().getClass().getName());
        }
        try {
            mCount.invoke(null, new String[]{"z"});
            show("wrongArr", "NO-THROW");
        } catch (Exception e) {
            showErr("wrongArr", e);
        }
        java.lang.reflect.Method mJoin = CALC.getMethod("join2", String[].class);
        show("joinEmpty", mJoin.invoke(null, (Object) new String[0]));
        try {
            mJoin.invoke(null, "a", "b");
            show("joinSpread", "NO-THROW");
        } catch (Exception e) {
            showErr("joinSpread", e);
        }
        show("joinArr", mJoin.invoke(null, (Object) new String[]{"x", "y"}));
        try {
            mJoin.invoke(null, (Object) null);
            show("jnull", "NO-THROW");
        } catch (Exception e) {
            showErr("jnull", e);
            show("jnullCause", e.getCause() == null ? "null" : e.getCause().getClass().getName());
        }

        // 6. widening of boxed actuals
        show("wideByte", mAddII.invoke(dflt, Byte.valueOf((byte) 1), Short.valueOf((short) 2)));
        java.lang.reflect.Method mWide = CALC.getMethod("wide", long.class);
        show("wideInt", mWide.invoke(dflt, Integer.valueOf(41)));

        // 7. arity / null / type errors
        try {
            mAddII.invoke(dflt, Integer.valueOf(1));
            show("arity", "NO-THROW");
        } catch (Exception e) {
            showErr("arity", e);
            showStarts("arityMsg", e, "wrong number of arguments");
        }
        try {
            mAddII.invoke(null, Integer.valueOf(1), Integer.valueOf(2));
            show("nullRecv", "NO-THROW");
        } catch (Exception e) {
            showErr("nullRecv", e);
        }
        try {
            mAddII.invoke(dflt, "nope", Integer.valueOf(2));
            show("badArg", "NO-THROW");
        } catch (Exception e) {
            showErr("badArg", e);
        }
        try {
            mAddII.invoke("notacalc", Integer.valueOf(1), Integer.valueOf(2));
            show("badRecv", "NO-THROW");
        } catch (Exception e) {
            showErr("badRecv", e);
            showStarts("recvMsg", e, "object is not an instance");
        }

        // 8. callee throws -> ITE
        java.lang.reflect.Method mBoom = CALC.getMethod("boom");
        try {
            mBoom.invoke(dflt);
            show("boom", "NO-THROW");
        } catch (Exception e) {
            showErr("boom", e);
            Throwable cause = e.getCause();
            show("boomCause", cause == null ? "null" : cause.getClass().getName() + ":" + cause.getMessage());
        }

        // 9. abstract / enum constructors
        try {
            ABS.getDeclaredConstructor().newInstance();
            show("absCtor", "NO-THROW");
        } catch (Exception e) {
            showErr("absCtor", e);
        }
        show("subCtor", ((AbsBase) SUB.getDeclaredConstructor().newInstance()).val());
        java.lang.reflect.Method mConcrete = ABS.getMethod("concrete");
        show("absConcrete", mConcrete.invoke(SUB.getDeclaredConstructor().newInstance()));
        java.lang.reflect.Method mVal = ABS.getMethod("val");
        show("absVal", mVal.invoke(SUB.getDeclaredConstructor().newInstance()));
        try {
            COLOR.getDeclaredConstructor(String.class, int.class).newInstance("X", Integer.valueOf(0));
            show("enumCtor", "NO-THROW");
        } catch (Exception e) {
            showErr("enumCtor", e);
            System.out.println("enumMsg=" + e.getMessage());
        }

        // 9b. non-nestmate private access is denied
        Class<?> helper = Helper.class;
        try {
            helper.getDeclaredConstructor().newInstance();
            show("helperCtor", "NO-THROW");
        } catch (Exception e) {
            showErr("helperCtor", e);
        }
        java.lang.reflect.Method mHid = helper.getDeclaredMethod("hid", int.class);
        java.lang.reflect.Constructor<?> hc = helper.getDeclaredConstructor();
        hc.setAccessible(true);
        Object h = hc.newInstance();
        try {
            mHid.invoke(h, Integer.valueOf(1));
            show("helperNoAccess", "NO-THROW");
        } catch (Exception e) {
            showErr("helperNoAccess", e);
        }
        mHid.setAccessible(true);
        show("helperAccess", mHid.invoke(h, Integer.valueOf(1)));

        // 9c. package and protected access (same package passes)
        java.lang.reflect.Method mPkg =
            CALC.getDeclaredMethod("pkgAdd", int.class);
        show("pkgSame", mPkg.invoke(dflt, Integer.valueOf(1)));
        java.lang.reflect.Method mProt =
            CALC.getDeclaredMethod("protAdd", int.class);
        show("protSame", mProt.invoke(dflt, Integer.valueOf(1)));
        java.lang.reflect.Field fProtF = CALC.getDeclaredField("protField");
        show("protField", fProtF.getInt(dflt));
        java.lang.reflect.Method mProtH = helper.getDeclaredMethod("protH", int.class);
        show("protHSame", mProtH.invoke(h, Integer.valueOf(1)));
        java.lang.reflect.Method mPkgH = helper.getDeclaredMethod("pkgH", int.class);
        show("pkgHSame", mPkgH.invoke(h, Integer.valueOf(1)));
        show("canSecret", mSecret.canAccess(dflt));
        show("canHid", mHid.canAccess(h));
        mHid.setAccessible(false);
        show("canHidOff", mHid.canAccess(h));

        // 9d. other-package access is denied; subclass protected passes
        Class<?> h2 = Class.forName("pkg.Helper2");
        Object h2o = h2.getDeclaredConstructor().newInstance();
        try {
            h2.getDeclaredMethod("who", String.class).invoke(h2o, "zed");
            show("protOther", "NO-THROW");
        } catch (Exception e) {
            showErr("protOther", e);
        }
        try {
            h2.getDeclaredMethod("pkgWho").invoke(h2o);
            show("pkgOther", "NO-THROW");
        } catch (Exception e) {
            showErr("pkgOther", e);
        }
        try {
            h2.getDeclaredMethod("hid2", int.class).invoke(h2o, Integer.valueOf(1));
            show("privOther", "NO-THROW");
        } catch (Exception e) {
            showErr("privOther", e);
        }
        try {
            show("protOtherF", h2.getDeclaredField("protF").getInt(h2o));
        } catch (Exception e) {
            showErr("protOtherF", e);
        }
        show("ctorName", c1.getName());
        Sub3.run();

        // 9e. member metadata
        show("retType", mAddII.getReturnType().getName());
        show("paramTypes", typeNames(mAddII.getParameterTypes()));
        show("paramCount", mAddII.getParameterCount());
        show("bridge", mAddII.isBridge());
        show("synth", mAddII.isSynthetic());
        java.lang.reflect.Method mChecked = CALC.getDeclaredMethod("checked");
        show("excTypes", typeNames(mChecked.getExceptionTypes()));
        try {
            mChecked.invoke(dflt);
            show("checked", "NO-THROW");
        } catch (Exception e) {
            showErr("checked", e);
            Throwable cause = e.getCause();
            show("checkedCause", cause == null ? "null" : cause.getClass().getName() + ":" + cause.getMessage());
        }
        show("ctorMods", c1.getModifiers());
        show("ctorDecl", c1.getDeclaringClass().getName());
        show("ctorParams", typeNames(c1.getParameterTypes()));
        show("ctorCount", c1.getParameterCount());
        show("ctorExc", c1.getExceptionTypes().length);
        java.lang.reflect.Constructor<?> cVar = CALC.getDeclaredConstructor(String[].class);
        show("ctorVarArgs", cVar.isVarArgs());
        show("ctorSynth", cVar.isSynthetic());
        Calc fromVar = (Calc) cVar.newInstance((Object) new String[]{"a", "b", "c"});
        show("ctorVar", fromVar.add(0, 0));
        try {
            cVar.newInstance("solo");
            show("ctorVarSingle", "NO-THROW");
        } catch (Exception e) {
            showErr("ctorVarSingle", e);
        }

        // 10. metadata breadth
        show("methods", CALC.getMethods().length);
        show("ctors", CALC.getDeclaredConstructors().length);
        show("mName", mAddII.getName());
        show("mMods", mSecret.getModifiers());
        show("varArgs", mCount.isVarArgs() + "," + mAddII.isVarArgs());
    }
    public static class Calc {
        int base;
        public Calc() { base = 10; }
        public Calc(int b) { base = b; }
        private Calc(String s) { base = s.length(); }
        public int add(int a, int b) { return base + a + b; }
        public double add(double a, double b) { return base + a + b; }
        public static String greet(String name) { return "hi " + name; }
        public static int count(int... xs) { int t = 0; for (int x : xs) t += x; return t; }
        public static String join2(String... parts) {
            String r = "";
            for (String p : parts) r = r + "[" + p + "]";
            return r;
        }
        public void boom() { throw new IllegalStateException("kaboom"); }
        private int secret(int x) { return x * 2; }
        public long wide(long v) { return v + 1; }
        public Calc(String... parts) { base = parts == null ? -1 : parts.length; }
        public void checked() throws CheckedEx { throw new CheckedEx(); }
        int pkgAdd(int a) { return base + a; }
        protected int protAdd(int a) { return base + a * 2; }
        protected int protField = 3;
    }
    public abstract static class AbsBase {
        public AbsBase() {}
        public abstract int val();
        public int concrete() { return 7; }
    }
    public static class SubImpl extends AbsBase {
        public SubImpl() {}
        public int val() { return 42; }
    }
    public enum Color { RED, GREEN; }
    public static class CheckedEx extends Exception {
        CheckedEx() { super("checked-boom"); }
    }
}
