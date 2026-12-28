import java.io.*;
import java.util.*;

/** Cases that deliberately diverge from the JVM: they throw a clear error. */
public class SerializationLimits {
    static void check(String label, Object value) {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            out.writeObject(value);
            System.out.println(label + ": wrote");
        } catch (NotSerializableException e) {
            System.out.println(label + ": " + e.getMessage());
        } catch (Exception e) {
            System.out.println(label + ": " + e.getClass().getName() + ": " + e.getMessage());
        }
    }

    static class NoCompare implements Comparator<Integer> {
        public int compare(Integer a, Integer b) {
            return a.compareTo(b);
        }
    }

    public static void main(String[] args) {
        TreeMap<Integer, String> comparedMap = new TreeMap<>(new NoCompare());
        comparedMap.put(1, "one");
        check("treemap-comparator", comparedMap);
        TreeSet<Integer> comparedSet = new TreeSet<>(new NoCompare());
        comparedSet.add(1);
        check("treeset-comparator", comparedSet);
    }
}
