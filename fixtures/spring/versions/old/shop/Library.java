package shop;

public class Library implements Service {
    public static int gone = 1;
    public String away = "away";

    public Library() {}

    public Library(String name) {}

    public static int removed(String text, long number) {
        return 1;
    }

    public String dropped(int[] numbers) {
        return "dropped";
    }

    public String kept() {
        return "old";
    }

    @Override
    public Object served(Library[] others) {
        return this;
    }
}
