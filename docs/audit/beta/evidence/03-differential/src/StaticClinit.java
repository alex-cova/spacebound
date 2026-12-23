class JdkLike {
    static int hits = 0;
}

class Holder {
    static int v;
    static {
        System.out.println("Holder.clinit");
        v = 9;
    }
    static int get() {
        System.out.println("Holder.get");
        return v;
    }
}

public class StaticClinit {
    public static void main(String[] args) {
        System.out.println("before");
        System.out.println("get=" + Holder.get());
        System.out.println("field=" + Holder.v);
        System.out.println("objects=" + java.util.Objects.equals("a", "a"));
    }
}
