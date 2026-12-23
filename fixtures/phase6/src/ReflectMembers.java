/** Closed-image reflection: Method / Constructor invoke for linked members. */
public final class ReflectMembers {
    public ReflectMembers() {}

    public static String echo(String s) {
        return s;
    }

    public void ping() {
        System.out.println("ping");
    }

    public int add(int a, int b) {
        return a + b;
    }

    public static void main(String[] args) throws Exception {
        echo("warm");
        ReflectMembers inst = new ReflectMembers();
        inst.ping();
        inst.add(1, 2);
        Class<?> c = ReflectMembers.class;
        java.lang.reflect.Method echo = c.getDeclaredMethod("echo", String.class);
        System.out.println((String) echo.invoke(null, "reflect-ok"));

        java.lang.reflect.Constructor<?> ctor = c.getDeclaredConstructor();
        Object o = ctor.newInstance();

        java.lang.reflect.Method ping = c.getDeclaredMethod("ping");
        ping.invoke(o);

        java.lang.reflect.Method add = c.getDeclaredMethod("add", int.class, int.class);
        System.out.println(add.invoke(o, 2, 3));
    }
}