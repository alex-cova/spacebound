import java.io.File;
import java.io.FileReader;
import java.io.FileWriter;
import java.util.ArrayList;
import java.util.HashMap;

public class CollectionsApp {
    public static void main(String[] args) throws Exception {
        ArrayList<String> list = new ArrayList<>();
        list.add("alpha");
        list.add("beta");
        System.out.println("size=" + list.size() + " get1=" + list.get(1));
        HashMap<String, Integer> map = new HashMap<>();
        map.put("a", 1);
        map.put("b", 2);
        System.out.println("map=" + map.get("a") + "," + map.get("b") + " contains=" + map.containsKey("b"));
        File f = File.createTempFile("sbcliaudit", ".txt");
        f.deleteOnExit();
        try (FileWriter w = new FileWriter(f)) {
            w.write(list.get(0) + "\n" + list.get(1) + "\n");
        }
        StringBuilder sb = new StringBuilder();
        try (FileReader r = new FileReader(f)) {
            int ch;
            while ((ch = r.read()) != -1) sb.append((char) ch);
        }
        System.out.print("file=" + sb);
        System.out.println("done");
    }
}
