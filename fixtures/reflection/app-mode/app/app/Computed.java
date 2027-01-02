package app;

/** A class of a dependency whose name is computed: only reachability metadata brings it into a program. */
public class Computed {
    public static void main(String[] args) throws Exception {
        String name = "dep.Na" + (args.length == 0 ? "med" : args[0]);
        System.out.println(Class.forName(name).getDeclaredConstructor().newInstance());
    }
}
