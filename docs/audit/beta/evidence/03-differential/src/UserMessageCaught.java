class AppEx extends RuntimeException {
    AppEx(String m) { super(m); }
}

public class UserMessageCaught {
    public static void main(String[] args) {
        try {
            throw new AppEx("user-msg");
        } catch (AppEx e) {
            System.out.println("msg=" + e.getMessage());
            System.out.println("cls=" + e.getClass().getName());
        }
        try {
            throw new RuntimeException("rt-msg");
        } catch (RuntimeException e) {
            System.out.println("rt=" + e.getMessage());
        }
        RuntimeException first = new RuntimeException("first");
        try {
            throw new AppEx("second");
        } catch (AppEx e2) {
            System.out.println("after firstMsg=" + first.getMessage() + " secondMsg=" + e2.getMessage());
        }
    }
}
