import java.util.ArrayList;

/// Exercises the real OpenJDK ArrayList: default growth past 10, an
/// explicit capacity that grows, and the negative-capacity message.
public class Main {
    public static void main(String[] args) {
        ArrayList<String> list = new ArrayList<String>();
        for (int i = 0; i < 20; i++) {
            list.add(String.valueOf(i));
        }
        Object[] grown = list.toArray();
        for (int i = 0; i < grown.length; i++) {
            System.out.println((String) grown[i]);
        }
        System.out.println(list.size());

        ArrayList<String> sized = new ArrayList<String>(4);
        sized.add("a");
        sized.add("b");
        sized.add("c");
        sized.add("d");
        sized.add("e");
        Object[] copied = sized.toArray();
        for (int i = 0; i < copied.length; i++) {
            System.out.println((String) copied[i]);
        }
        System.out.println(sized.size());

        try {
            new ArrayList<String>(-1);
            System.out.println("missing");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
    }
}
