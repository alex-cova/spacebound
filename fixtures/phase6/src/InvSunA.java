/** Codegen inventory probe: two classes with unsupported sun.* literals. */
public class InvSunA {
    public static void main(String[] args) {
        InvSunB.touch();
        touchA();
    }

    static void touchA() {
        Class<?> c = sun.util.spi.CalendarProvider.class;
        if (c != null) {
            System.out.println("never");
        }
    }
}

class InvSunB {
    static void touch() {
        Class<?> c = sun.util.calendar.BaseCalendar.class;
        if (c != null) {
            System.out.println("never");
        }
    }
}