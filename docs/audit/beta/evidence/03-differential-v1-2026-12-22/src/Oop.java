interface Greeter {
    String greet(String n);
    default String bang(String n) {
        return greet(n) + "!";
    }
}

class Base {
    int x;
    Base(int x) {
        this.x = x;
        System.out.println("Base.<init> " + x);
    }
    String who() { return "Base"; }
    static String stat() { return "Base.stat"; }
}

class Sub extends Base implements Greeter {
    Sub(int x) {
        super(x);
        System.out.println("Sub.<init> " + x);
    }
    String who() { return "Sub"; }
    public String greet(String n) { return "hi " + n + " " + x; }
    static String stat() { return "Sub.stat"; }
}

public class Oop {
    public static void main(String[] args) {
        Base b = new Sub(3);
        System.out.println("who=" + b.who());
        System.out.println("statBase=" + Base.stat());
        System.out.println("statSub=" + Sub.stat());
        Greeter g = (Greeter) b;
        System.out.println("greet=" + g.greet("a"));
        System.out.println("bang=" + g.bang("a"));
        System.out.println("instSub=" + (b instanceof Sub));
        System.out.println("instGreeter=" + (b instanceof Greeter));
        Object o = new Object() {
            public String toString() { return "anon"; }
        };
        System.out.println("anon=" + o);
        class Local {
            String v() { return "local"; }
        }
        System.out.println("local=" + new Local().v());
        System.out.println("nest=" + Nest.Inner.v());
        overload(1);
        overload("x");
    }

    static class Nest {
        static class Inner {
            static String v() { return "inner"; }
        }
    }

    static void overload(int x) { System.out.println("ov=int " + x); }
    static void overload(String x) { System.out.println("ov=str " + x); }
}
