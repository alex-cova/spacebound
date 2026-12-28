import shop.Library;
import shop.Part;
import shop.Service;

/** Compiled with another version of a library than the one it runs with. */
public class OtherVersion {
    interface Attempt {
        Object run();
    }

    private static int finished;

    private static void attempt(String what, Attempt attempt) {
        try {
            System.out.println(what + " " + attempt.run());
        } catch (NoSuchMethodError | NoSuchFieldError e) {
            System.out.println(what + " " + e.getClass().getSimpleName() + " " + e.getMessage());
        } finally {
            finished++;
        }
    }

    public static void main(String[] args) {
        Library library = new Library();
        Service service = library;
        attempt("kept", library::kept);
        attempt("static", () -> Library.removed("a", 2L));
        attempt("instance", () -> library.dropped(new int[] {1}));
        attempt("interface", () -> service.served(new Library[0]));
        attempt("constructor", () -> new Library("name"));
        // Object has a constructor like the one that is gone.
        attempt("same as of a superclass", () -> new Part());
        attempt("static field", () -> Library.gone);
        attempt("set field", () -> Library.gone = 5);
        attempt("field", () -> library.away);
        attempt("no object", () -> ((Library) null).dropped(null));
        System.out.println(finished);
    }
}
