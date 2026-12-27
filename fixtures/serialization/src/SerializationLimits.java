import java.io.*;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.*;

/** Cases that deliberately diverge from the JVM: they throw a clear error. */
public class SerializationLimits {
    record Point(int x, int y) implements Serializable {
    }

    static class WriteHook implements Serializable {
        private void writeObject(ObjectOutputStream out) throws IOException {
        }
    }

    static class SuperHook extends WriteHook {
    }

    static class ReadHook implements Serializable {
        private void readObject(ObjectInputStream in) throws IOException, ClassNotFoundException {
        }
    }

    static class NoDataHook implements Serializable {
        private void readObjectNoData() throws ObjectStreamException {
        }
    }

    static class ReplaceHook implements Serializable {
        private Object writeReplace() throws ObjectStreamException {
            return this;
        }
    }

    static class ResolveHook implements Serializable {
        private Object readResolve() throws ObjectStreamException {
            return this;
        }
    }

    static class PersistentFieldsHook implements Serializable {
        private static final ObjectStreamField[] serialPersistentFields = new ObjectStreamField[0];
    }

    static class Externalized implements Externalizable {
        public Externalized() {
        }

        public void writeExternal(ObjectOutput out) throws IOException {
        }

        public void readExternal(ObjectInput in) throws IOException, ClassNotFoundException {
        }
    }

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

    public static void main(String[] args) {
        check("bigdecimal", new BigDecimal("1.23"));
        check("localdate", LocalDate.of(2020, 1, 2));
        check("list-of", List.of("a", "b"));
        EnumMap<java.time.DayOfWeek, String> enumMap = new EnumMap<>(java.time.DayOfWeek.class);
        enumMap.put(java.time.DayOfWeek.MONDAY, "m");
        check("enummap", enumMap);
        PriorityQueue<Integer> queue = new PriorityQueue<>(List.of(3, 1, 2));
        check("priorityqueue", queue);
        check("exception", new RuntimeException("boom"));
        check("record", new Point(1, 2));
        TreeMap<Integer, String> comparedMap = new TreeMap<>(Comparator.reverseOrder());
        comparedMap.put(1, "one");
        check("treemap-comparator", comparedMap);
        TreeSet<Integer> comparedSet = new TreeSet<>(Comparator.reverseOrder());
        comparedSet.add(1);
        check("treeset-comparator", comparedSet);
        check("write-hook", new WriteHook());
        check("super-hook", new SuperHook());
        check("read-hook", new ReadHook());
        check("nodata-hook", new NoDataHook());
        check("replace-hook", new ReplaceHook());
        check("resolve-hook", new ResolveHook());
        check("persistent-fields", new PersistentFieldsHook());
        check("externalizable", new Externalized());
    }
}
