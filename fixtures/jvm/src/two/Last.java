package two;

/** Overrides the method of `one.Leaf`, which is public there, and through it that of `one.Base`. */
public class Last extends one.Leaf {
    @Override
    public String opened(int number) {
        return "Last.opened " + number;
    }

    String packaged() {
        return "Last.packaged";
    }
}
