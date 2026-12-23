class AppException extends Exception {
    AppException(String m) { super(m); }
}

public class UserMessage {
    public static void main(String[] args) {
        try {
            throw new AppException("user-msg");
        } catch (AppException e) {
            System.out.println("msg=" + e.getMessage());
            System.out.println("str=" + e.toString());
        }
        try {
            throw new RuntimeException("rt-msg");
        } catch (RuntimeException e) {
            System.out.println("rt=" + e.getMessage());
        }
        try {
            throw new IllegalStateException("first");
        } catch (IllegalStateException e) {
            try {
                throw new AppException("second");
            } catch (AppException e2) {
                System.out.println("after-second firstMsg=" + e.getMessage() + " secondMsg=" + e2.getMessage());
            }
        }
    }
}
