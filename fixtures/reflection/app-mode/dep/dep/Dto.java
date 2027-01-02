package dep;

/** What a mapper does with a class that the application names: its fields and its constructor. */
public class Dto {
    private String title;
    private int count;

    @Override
    public String toString() {
        return title + " " + count;
    }
}
