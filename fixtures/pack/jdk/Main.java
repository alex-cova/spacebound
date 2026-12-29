import java.util.ArrayList;

/** A project using a precompiled JDK dependency pack under --no-default-jdk. */
public class Main {
    public static void main(String[] args) {
        ArrayList<String> list = new ArrayList<>();
        list.add("alpha");
        list.add("beta");
        list.add("gamma");
        System.out.println(list.size());
        System.out.println(list.get(1));
    }
}
