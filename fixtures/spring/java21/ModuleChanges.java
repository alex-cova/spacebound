import java.util.Set;

/** What a program can change about its own module and one of the JDK. */
public class ModuleChanges {
    interface Change {
        Object run();
    }

    private static void attempt(String what, Change change) {
        try {
            System.out.println(what + " " + change.run());
        } catch (IllegalArgumentException | IllegalCallerException | NullPointerException e) {
            System.out.println(what + " " + e.getClass().getSimpleName() + " "
                    + String.valueOf(e.getMessage()).replaceAll("@[0-9a-f]+", ""));
        }
    }

    public static void main(String[] args) {
        Module own = ModuleChanges.class.getModule();
        Module base = String.class.getModule();
        attempt("reads", () -> own.addReads(base) == own);
        attempt("exports", () -> own.addExports("any.name", base) == own);
        attempt("opens", () -> own.addOpens("any.name", base) == own);
        attempt("base reads", () -> base.addReads(own));
        attempt("base exports", () -> base.addExports("java.lang", own));
        attempt("base opens", () -> base.addOpens("java.lang", own));
        attempt("no module", () -> own.addReads(null));
        attempt("no package", () -> own.addExports(null, base));
        attempt("annotations", () -> own.getAnnotations().length + own.getDeclaredAnnotations().length);
        attempt("annotation", () -> own.getAnnotation(Deprecated.class));
        attempt("packages", () -> own.getPackages().equals(Set.of("")));
    }
}
