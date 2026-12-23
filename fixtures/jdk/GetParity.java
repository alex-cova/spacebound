import java.util.ArrayList;

/// JVM baseline for ArrayList.get: values at 0 and 1, then the
/// IndexOutOfBoundsException text for -1, 2, 5, and an empty list.
public class GetParity {
    static void bounds(ArrayList<String> list, int index) {
        try {
            list.get(index);
            System.out.println("missing");
        } catch (IndexOutOfBoundsException e) {
            System.out.println(e.getClass().getSimpleName() + ": " + e.getMessage());
        }
    }

    public static void main(String[] args) {
        ArrayList<String> list = new ArrayList<String>();
        list.add("a");
        list.add("b");
        System.out.println(list.get(0));
        System.out.println(list.get(1));
        bounds(list, -1);
        bounds(list, 2);
        bounds(list, 5);
        bounds(new ArrayList<String>(), 0);
    }
}
