import java.util.HashMap;

public class HashMapOnly {
    public static void main(String[] args) {
        HashMap<String, String> map = new HashMap<String, String>();
        map.put("k", "v");
        System.out.println("get=" + map.get("k"));
        System.out.println("size=" + map.size());
        System.out.println("contains=" + map.containsKey("k"));
    }
}
