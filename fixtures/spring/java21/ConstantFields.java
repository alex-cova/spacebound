import java.lang.reflect.Field;

/** Constants, which the compiler copies into the code that uses them, read by reflection. */
public class ConstantFields {
    static class Constants {
        public static final byte SMALL = -5;
        public static final char LETTER = 'x';
        public static final boolean FLAG = true;
        public static final short SHORT = 300;
        public static final int NUMBER = 9;
        public static final long LONG = 7;
        public static final float HALF = 1.5f;
        public static final double DOUBLE = 2.5;
        public static final String TEXT = "text";
    }

    interface Limits {
        char LAST = '~';
        byte MOST = 127;
    }

    public static void main(String[] args) throws IllegalAccessException {
        for (Class<?> type : new Class<?>[] {Constants.class, Limits.class}) {
            for (Field field : type.getFields()) {
                System.out.println(field.getName() + " " + field.get(null));
            }
        }
    }
}
