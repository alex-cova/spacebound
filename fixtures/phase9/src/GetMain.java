import java.util.ArrayList;

/// Calls ArrayList.get, which the archive does not provide.
public class GetMain {
    public static void main(String[] args) {
        ArrayList<String> list = new ArrayList<String>();
        list.add("x");
        System.out.println(list.get(0));
    }
}
