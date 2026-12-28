import java.lang.reflect.Field;
import java.util.zip.ZipEntry;

/** Public fields of superclasses and interfaces, found by reflection. */
public class InheritedFields {
    interface First {
        int ONLY_FIRST = 1;
        int BOTH = 2;
    }

    interface Second extends First {
        String TEXT = "text";
        int BOTH = 3;
    }

    static class Parent implements First {
        public int parent;
        public static int BOTH = 4;
    }

    static class Child extends Parent implements Second, First {
        public int child;
    }

    public static void main(String[] args) {
        for (Class<?> type : new Class<?>[] {First.class, Second.class, Parent.class, Child.class, ZipEntry.class}) {
            System.out.println(type);
            for (Field field : type.getFields()) {
                System.out.println("  " + field);
            }
        }
        for (String name : new String[] {"ONLY_FIRST", "TEXT", "BOTH", "parent", "child", "none"}) {
            try {
                System.out.println(Child.class.getField(name));
            } catch (NoSuchFieldException e) {
                System.out.println(e);
            }
        }
    }
}
