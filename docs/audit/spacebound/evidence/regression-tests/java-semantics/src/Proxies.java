// java.lang.reflect.Proxy: dispatch to the handler for interface methods and
// Object methods, primitive returns (null -> NPE, wrong box -> CCE), undeclared
// checked exceptions, default methods through InvocationHandler.invokeDefault,
// proxy classes shared per interface list, isProxyClass and getInvocationHandler.
import java.lang.reflect.*;
import java.util.*;

public class Proxies {
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    interface Greeter { String greet(String who); default String twice(String who) { return greet(who) + greet(who); } }
    interface Counter { int next(); long big(); char ch(); boolean flag(); void run(); }
    interface Checked { void io() throws java.io.IOException; void none(); }

    public static void main(String[] args) throws Exception {
        List<String> calls = new ArrayList<>();
        InvocationHandler h = (proxy, method, a) -> {
            calls.add(method.getDeclaringClass().getSimpleName() + "." + method.getName() + "/" + (a == null ? 0 : a.length));
            if (method.isDefault()) return InvocationHandler.invokeDefault(proxy, method, a);
            return switch (method.getName()) {
                case "greet" -> "hi " + a[0] + ";";
                case "toString" -> "proxy-object";
                case "hashCode" -> 123;
                case "equals" -> a[0] == proxy;
                default -> null;
            };
        };
        Greeter g = (Greeter) Proxy.newProxyInstance(Greeter.class.getClassLoader(), new Class<?>[]{Greeter.class}, h);
        p("greet", g.greet("bob"));
        p("default", g.twice("al"));
        p("toString", g.toString() + " " + g);
        p("hashCode", g.hashCode());
        p("equals", g.equals(g) + " " + g.equals("x"));
        p("calls", calls);
        p("isProxyClass", Proxy.isProxyClass(g.getClass()) + " " + Proxy.isProxyClass(String.class));
        p("handler", Proxy.getInvocationHandler(g) == h);
        p("instanceof", (g instanceof Proxy) + " " + (g instanceof Greeter));
        Greeter g2 = (Greeter) Proxy.newProxyInstance(Greeter.class.getClassLoader(), new Class<?>[]{Greeter.class}, h);
        p("same proxy class", g.getClass() == g2.getClass());
        p("class is final, super is Proxy", Modifier.isFinal(g.getClass().getModifiers()) + " " + (g.getClass().getSuperclass() == Proxy.class));
        Object[] ret = {null};
        Counter c = (Counter) Proxy.newProxyInstance(Counter.class.getClassLoader(), new Class<?>[]{Counter.class}, (proxy, method, a) -> ret[0]);
        try { c.next(); } catch (NullPointerException e) { p("null for int", "NPE"); }
        ret[0] = 5L;
        try { c.next(); } catch (ClassCastException e) { p("long for int", "CCE"); }
        p("long ok", c.big());
        ret[0] = 'x';
        p("char", c.ch());
        ret[0] = true;
        p("boolean", c.flag());
        ret[0] = "anything";
        c.run();
        p("void ignores result", true);
        Checked ck = (Checked) Proxy.newProxyInstance(Checked.class.getClassLoader(), new Class<?>[]{Checked.class}, (proxy, method, a) -> { throw new java.io.IOException("from handler " + method.getName()); });
        try { ck.io(); } catch (java.io.IOException e) { p("declared", e.getMessage()); }
        try { ck.none(); } catch (UndeclaredThrowableException e) { p("undeclared", e.getUndeclaredThrowable().getMessage()); }
        catch (Exception e) { p("undeclared NOT wrapped", e.getClass().getSimpleName()); }
        Checked err = (Checked) Proxy.newProxyInstance(Checked.class.getClassLoader(), new Class<?>[]{Checked.class}, (proxy, method, a) -> { throw new AssertionError("error"); });
        try { err.none(); } catch (AssertionError e) { p("error passes", e.getMessage()); }
        Object both = Proxy.newProxyInstance(Proxies.class.getClassLoader(), new Class<?>[]{Greeter.class, Comparable.class},
                (proxy, method, a) -> method.getName().equals("compareTo") ? 0 : "both " + method.getName());
        p("two interfaces", ((Greeter) both).greet("z") + " " + new TreeSet<>(List.of(both)).size());
        @SuppressWarnings("unchecked")
        Comparator<String> cmp = (Comparator<String>) Proxy.newProxyInstance(Proxies.class.getClassLoader(), new Class<?>[]{Comparator.class},
                (proxy, method, a) -> method.getName().equals("compare") ? ((String) a[1]).compareTo((String) a[0]) : null);
        String[] words = {"b", "c", "a"};
        Arrays.sort(words, cmp);
        p("JDK interface proxy", Arrays.toString(words));
        try { Proxy.newProxyInstance(null, new Class<?>[]{String.class}, h); } catch (IllegalArgumentException e) { p("not an interface", "IAE"); }
        Method m = Greeter.class.getMethod("greet", String.class);
        p("invoke through reflection", m.invoke(g, "ref"));
    }
}
