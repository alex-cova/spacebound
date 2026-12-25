import java.lang.reflect.InvocationTargetException;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Function;

/** Exceptions that override what they inherit from Throwable, and classes that only share the names. */
public class ExceptionMethods {
    static class Coded extends Exception {
        final int code;

        Coded(String message, int code) {
            super(message);
            this.code = code;
        }

        @Override public String getMessage() {
            return super.getMessage() + " (code " + code + ")";
        }
    }

    static class Special extends Coded {
        Special(String message) {
            super(message, 1);
        }

        @Override public String getMessage() {
            return "special " + super.getMessage();
        }
    }

    static class Named extends RuntimeException {
        Named(String message, Throwable cause) {
            super(message, cause);
        }

        @Override public String toString() {
            return "Named[" + getMessage() + "] " + super.toString();
        }
    }

    static class Localized extends RuntimeException {
        Localized(String message) {
            super(message);
        }

        @Override public String getLocalizedMessage() {
            return "local " + getMessage();
        }
    }

    static class Target extends RuntimeException {
        private final Throwable target;

        Target(Throwable target) {
            super((Throwable) null);
            this.target = target;
        }

        @Override public Throwable getCause() {
            return target;
        }
    }

    static class Plain extends RuntimeException {
        Plain(Throwable cause) {
            super(cause);
        }
    }

    enum Size { SMALL, LARGE { } }

    interface HasMessage {
        String getMessage();
    }

    static class Failure extends RuntimeException implements HasMessage {
        Failure(String message) {
            super(message);
        }
    }

    /** Not an exception. */
    static class Letter implements HasMessage {
        final String text;

        Letter(String text) {
            this.text = text;
        }

        public String getMessage() {
            return text;
        }

        public String getLocalizedMessage() {
            return "localized " + text;
        }

        public Throwable getCause() {
            return new IllegalStateException("cause of " + text);
        }

        public Class<?> getDeclaringClass() {
            return ExceptionMethods.class;
        }
    }

    static void show(Throwable t) {
        System.out.println(t.getMessage() + " | " + t.getLocalizedMessage() + " | " + t.toString() + " | " + t
            + " | " + t.getCause());
    }

    public static void main(String[] args) {
        Coded coded = new Coded("bad", 7);
        System.out.println(coded.getMessage() + " | " + coded.toString() + " | " + coded);
        System.out.println(coded);
        List<Throwable> all = new ArrayList<>(List.of(
            coded, new Special("one"), new Named("n", coded), new Localized("l"), new Target(coded),
            new Plain(coded), new Plain(null), new Failure("f"), new IllegalStateException("built in", coded)));
        for (Throwable t : all) show(t);
        HasMessage[] messages = {new Letter("hello"), new Failure("failed")};
        for (HasMessage m : messages) System.out.println(m.getMessage());
        Letter letter = new Letter("dear");
        System.out.println(letter.getMessage() + " " + letter.getLocalizedMessage() + " " + letter.getCause()
            + " " + letter.getDeclaringClass().getName() + " " + Size.LARGE.getDeclaringClass().getName()
            + " " + Size.LARGE.compareTo(Size.SMALL));
        Function<Coded, String> message = Coded::getMessage;
        System.out.println(message.apply(coded));
        try {
            throw new Special("thrown");
        } catch (Exception e) {
            System.out.println(e.getMessage() + " " + e);
        }
        InvocationTargetException wrapped = new InvocationTargetException(coded);
        System.out.println(wrapped + " " + wrapped.getMessage() + " " + (wrapped.getCause() == coded)
            + " " + (wrapped.getTargetException() == coded));
        Named last = new Named("last", new Target(new Special("deep")));
        last.addSuppressed(new Localized("suppressed"));
        throw last;
    }
}
