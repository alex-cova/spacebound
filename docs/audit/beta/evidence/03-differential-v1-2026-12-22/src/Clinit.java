class A {
    static int v;
    static {
        System.out.println("A.clinit");
        v = 1;
    }
    static int get() {
        System.out.println("A.get");
        return v;
    }
}

class B extends A {
    static {
        System.out.println("B.clinit");
    }
    static int w = 2;
}

class Fail {
    static int x = boom();
    static int boom() {
        System.out.println("Fail.boom");
        throw new RuntimeException("clinit-fail");
    }
}

public class Clinit {
    public static void main(String[] args) {
        System.out.println("before B");
        System.out.println("B.w=" + B.w);
        System.out.println("A.get=" + A.get());
        try {
            System.out.println("Fail.x=" + Fail.x);
        } catch (Throwable t) {
            System.out.println("first=" + t.getClass().getName());
        }
        try {
            System.out.println("Fail.x2=" + Fail.x);
        } catch (Throwable t) {
            System.out.println("second=" + t.getClass().getName());
        }
    }
}
