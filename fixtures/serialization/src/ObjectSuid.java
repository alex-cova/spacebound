import java.io.ObjectStreamClass;
import java.io.Serializable;

/** ObjectStreamClass serialVersionUID and toString parity with the JVM. */
public class ObjectSuid implements Serializable {
    private static final long serialVersionUID = 123456789L;

    int x;

    static class Inner implements Serializable {
        String s;

        Inner(String s) {
            this.s = s;
        }

        private void foo() {}
    }

    static class Explicit implements Serializable {
        private static final long serialVersionUID = 42L;
        int y;
    }

    static class WithClinit implements Serializable {
        static int z;

        static {
            z = 7;
        }

        String q;
    }

    enum Color {
        RED, GREEN
    }

    static class Base implements Serializable {
        long a;
        protected transient String skip;
    }

    static class Child extends Base {
        transient int t;
        double d;
        private String hidden;
    }

    public static void main(String[] args) {
        Class<?>[] classes = {
            ObjectSuid.class, Inner.class, Explicit.class, WithClinit.class,
            Color.class, Base.class, Child.class, String[].class
        };
        for (int i = 0; i < classes.length; i++) {
            ObjectStreamClass descriptor = ObjectStreamClass.lookup(classes[i]);
            System.out.println(classes[i].getName() + " suid=" + descriptor.getSerialVersionUID()
                    + " str=" + descriptor.toString());
        }
    }
}
