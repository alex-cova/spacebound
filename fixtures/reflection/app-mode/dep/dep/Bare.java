package dep;

/** The application only asks an instance of it for its class's annotations. */
@Mark("bare")
public class Bare {
    public static Object one() {
        return new Bare();
    }
}
