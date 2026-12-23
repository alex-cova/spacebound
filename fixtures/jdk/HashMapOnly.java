import java.util.HashMap;

/// Default-admit JVM parity: the default JDK slice compiles plain
/// HashMap use without explicit --admit roots.
public class HashMapOnly {
    public static void main(String[] args) {
        HashMap<String, String> map = new HashMap<String, String>();
        map.put("k", "v");
        System.out.println("get=" + map.get("k"));
        System.out.println("size=" + map.size());
        System.out.println("contains=" + map.containsKey("k"));
    }
}
