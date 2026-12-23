import java.util.ArrayList;

/// Default-admit JVM parity: the default JDK slice compiles plain
/// ArrayList use without explicit --admit roots.
public class ArrayListOnly {
    public static void main(String[] args) {
        ArrayList<String> list = new ArrayList<String>();
        list.add("a");
        list.add("b");
        System.out.println("size=" + list.size());
        System.out.println("get0=" + list.get(0));
        System.out.println("get1=" + list.get(1));
    }
}
