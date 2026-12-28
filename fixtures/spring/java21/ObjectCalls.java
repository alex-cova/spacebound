import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;

/** Asks objects for a method by its name, as libraries do for a method that the interface does not have. */
public class ObjectCalls {
    interface Shape {
        String name();
    }

    abstract static class Base implements Shape {
        /** Nothing but the lookup names this method. */
        public String scaled(int factor) {
            return name() + " x " + factor;
        }

        public String moved(String place) {
            return name() + " to " + place;
        }
    }

    static class Circle extends Base {
        @Override
        public String name() {
            return "circle";
        }
    }

    static class Line implements Shape {
        @Override
        public String name() {
            return "line";
        }
    }

    static String scaled(Shape shape) throws ReflectiveOperationException {
        try {
            return (String) shape.getClass().getMethod("scaled", int.class).invoke(shape, 3);
        } catch (NoSuchMethodException missing) {
            return missing.getMessage();
        }
    }

    static String moved(Shape shape, MethodType type) throws Throwable {
        try {
            return (String) MethodHandles.lookup().findVirtual(shape.getClass(), "moved", type).invoke(shape, "left");
        } catch (NoSuchMethodException missing) {
            return missing.getMessage();
        }
    }

    public static void main(String[] args) throws Throwable {
        MethodType type = MethodType.methodType(String.class, String.class);
        for (Shape shape : new Shape[] {new Circle(), new Line()}) {
            System.out.println(scaled(shape));
            System.out.println(moved(shape, type));
        }
    }
}
