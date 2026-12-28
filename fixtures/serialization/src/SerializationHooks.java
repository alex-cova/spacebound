import java.io.*;
import java.lang.invoke.MethodType;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.time.DayOfWeek;
import java.time.LocalDate;
import java.util.*;

/** Serialization hooks, records and JDK types that compare with the JVM. */
public class SerializationHooks {
    record Point(int x, String label) implements Serializable {
    }

    record Empty() implements Serializable {
    }

    record Pair(int a, long b, String s) implements Serializable {
    }

    static class CustomIO implements Serializable {
        int value;
        String note;
        transient int absent = 77;

        CustomIO(int value, String note) {
            this.value = value;
            this.note = note;
        }

        private void writeObject(ObjectOutputStream out) throws IOException {
            out.defaultWriteObject();
            out.writeInt(value * 2);
        }

        private void readObject(ObjectInputStream in) throws IOException, ClassNotFoundException {
            in.defaultReadObject();
            int doubled = in.readInt();
            value = doubled / 2;
        }
    }

    static class BaseHook implements Serializable {
        int base;

        BaseHook(int base) {
            this.base = base;
        }

        private void writeObject(ObjectOutputStream out) throws IOException {
            out.defaultWriteObject();
            out.writeUTF("base");
        }

        private void readObject(ObjectInputStream in) throws IOException, ClassNotFoundException {
            in.defaultReadObject();
            in.readUTF();
        }
    }

    static class SubHook extends BaseHook {
        int sub;

        SubHook(int base, int sub) {
            super(base);
            this.sub = sub;
        }
    }

    static class NoDataHook implements Serializable {
        int value = 12;

        private void readObjectNoData() throws ObjectStreamException {
        }
    }

    static class ReplaceHook implements Serializable {
        int value = 5;

        private Object writeReplace() throws ObjectStreamException {
            return this;
        }
    }

    static class ResolveHook implements Serializable {
        int value = 6;

        private Object readResolve() throws ObjectStreamException {
            return this;
        }
    }

    static class Wrapped implements Serializable {
        int value;

        Wrapped(int value) {
            this.value = value;
        }

        private Object writeReplace() throws ObjectStreamException {
            return new Proxy(value * 3);
        }
    }

    static class Proxy implements Serializable {
        int value;

        Proxy(int value) {
            this.value = value;
        }

        private Object readResolve() throws ObjectStreamException {
            return new Wrapped(value / 3);
        }
    }

    static class Externalized implements Externalizable {
        int x;
        String s;

        public Externalized() {
        }

        Externalized(int x, String s) {
            this.x = x;
            this.s = s;
        }

        public void writeExternal(ObjectOutput out) throws IOException {
            out.writeInt(x + 1);
            out.writeUTF(s);
        }

        public void readExternal(ObjectInput in) throws IOException, ClassNotFoundException {
            x = in.readInt() - 1;
            s = in.readUTF();
        }
    }

    static class PersistentFieldsHook implements Serializable {
        int one = 11;
        int two = 22;
        transient int skip = 33;
        private static final ObjectStreamField[] serialPersistentFields = {
            new ObjectStreamField("one", int.class)
        };
    }

    static class ByLength implements Comparator<String>, Serializable {
        public int compare(String a, String b) {
            int byLength = Integer.compare(a.length(), b.length());
            return byLength != 0 ? byLength : a.compareTo(b);
        }

        @Override
        public String toString() {
            return "length-asc";
        }
    }

    static class MyException extends RuntimeException {
        int code;

        MyException(String message, int code, Throwable cause) {
            super(message, cause);
            this.code = code;
        }

        private void writeObject(ObjectOutputStream out) throws IOException {
            out.defaultWriteObject();
        }

        private void readObject(ObjectInputStream in) throws IOException, ClassNotFoundException {
            in.defaultReadObject();
        }
    }

    static Object roundTrip(Object value) throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            out.writeObject(value);
        }
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(bytes.toByteArray()))) {
            return in.readObject();
        }
    }

    public static void main(String[] args) throws Exception {
        BigDecimal decimal = (BigDecimal) roundTrip(new BigDecimal("1.23"));
        System.out.println("decimal=" + decimal + " " + decimal.scale() + " " + decimal.precision());
        System.out.println("negative=" + roundTrip(new BigDecimal("-0.000123400")));
        System.out.println("integer=" + roundTrip(new BigInteger("123456789012345678901234567890")));
        System.out.println("date=" + roundTrip(LocalDate.of(2020, 1, 2)));
        System.out.println("date2=" + roundTrip(LocalDate.of(1999, 12, 31)));

        List<String> list = cast(roundTrip(List.of("a", "b")));
        System.out.println("list=" + list + " " + list.getClass().getName());
        Set<String> set = cast(roundTrip(Set.of("x", "y")));
        System.out.println("set=" + new TreeSet<>(set) + " " + set.getClass().getName());
        Map<String, String> map = cast(roundTrip(Map.of("k", "v")));
        System.out.println("map=" + map + " " + map.getClass().getName());

        EnumMap<DayOfWeek, String> enumMap = new EnumMap<>(DayOfWeek.class);
        enumMap.put(DayOfWeek.MONDAY, "m");
        enumMap.put(DayOfWeek.FRIDAY, "f");
        EnumMap<?, ?> enumCopy = (EnumMap<?, ?>) roundTrip(enumMap);
        System.out.println("enummap=" + enumCopy + " " + enumCopy.get(DayOfWeek.FRIDAY));

        PriorityQueue<Integer> queue = new PriorityQueue<>(List.of(3, 1, 2));
        PriorityQueue<?> queueCopy = (PriorityQueue<?>) roundTrip(queue);
        ArrayList<Integer> drained = new ArrayList<>();
        while (!queueCopy.isEmpty()) {
            drained.add((Integer) queueCopy.poll());
        }
        System.out.println("queue=" + drained);

        TreeSet<Integer> naturalSet = new TreeSet<>(List.of(3, 1, 2));
        System.out.println("treeset=" + roundTrip(naturalSet));
        TreeMap<String, Integer> naturalMap = new TreeMap<>();
        naturalMap.put("b", 2);
        naturalMap.put("a", 1);
        System.out.println("treemap=" + roundTrip(naturalMap));
        TreeSet<String> comparedSet = new TreeSet<>(new ByLength());
        comparedSet.addAll(List.of("bbb", "a", "cc"));
        TreeSet<?> comparedSetCopy = (TreeSet<?>) roundTrip(comparedSet);
        System.out.println("compared-set=" + comparedSetCopy + " " + comparedSetCopy.comparator());
        TreeMap<String, Integer> comparedMap = new TreeMap<>(new ByLength());
        comparedMap.put("bbb", 3);
        comparedMap.put("a", 1);
        comparedMap.put("cc", 2);
        TreeMap<?, ?> comparedMapCopy = (TreeMap<?, ?>) roundTrip(comparedMap);
        System.out.println("compared-map=" + comparedMapCopy + " " + comparedMapCopy.comparator());

        CustomIO custom = (CustomIO) roundTrip(new CustomIO(5, "n"));
        System.out.println("custom=" + custom.value + " " + custom.note + " " + custom.absent);
        SubHook sub = (SubHook) roundTrip(new SubHook(1, 2));
        System.out.println("sub=" + sub.base + " " + sub.sub);
        NoDataHook noData = (NoDataHook) roundTrip(new NoDataHook());
        System.out.println("nodata=" + noData.value);
        ReplaceHook replace = (ReplaceHook) roundTrip(new ReplaceHook());
        System.out.println("replace=" + replace.value);
        ResolveHook resolve = (ResolveHook) roundTrip(new ResolveHook());
        System.out.println("resolve=" + resolve.value);
        Wrapped wrapped = (Wrapped) roundTrip(new Wrapped(7));
        System.out.println("wrapped=" + wrapped.value + " " + wrapped.getClass().getName());
        Externalized external = (Externalized) roundTrip(new Externalized(9, "s"));
        System.out.println("external=" + external.x + " " + external.s);
        PersistentFieldsHook persistent = (PersistentFieldsHook) roundTrip(new PersistentFieldsHook());
        System.out.println("persistent=" + persistent.one + " " + persistent.two + " " + persistent.skip);

        IOException root = new IOException("root cause");
        MyException exception = new MyException("top", 42, root);
        exception.addSuppressed(new IllegalStateException("suppressed"));
        MyException exceptionCopy = (MyException) roundTrip(exception);
        System.out.println("exception=" + exceptionCopy + " " + exceptionCopy.code + " "
                + exceptionCopy.getCause() + " " + Arrays.toString(exceptionCopy.getSuppressed()));
        StackTraceElement frame = exceptionCopy.getStackTrace()[0];
        System.out.println("frame=" + frame.getClassName() + "." + frame.getMethodName()
                + "(" + frame.getFileName() + ":" + frame.getLineNumber() + ")");
        RuntimeException runtime = (RuntimeException) roundTrip(new RuntimeException("boom"));
        System.out.println("runtime=" + runtime + " " + runtime.getCause());

        Point point = (Point) roundTrip(new Point(4, "hi"));
        System.out.println("record=" + point + " " + point.x() + " " + point.label());
        System.out.println("empty=" + roundTrip(new Empty()));
        System.out.println("pair=" + roundTrip(new Pair(7, 1234567890123L, "hi")));
        System.out.println("methodtype=" + roundTrip(MethodType.methodType(int.class, String.class)));
    }

    @SuppressWarnings("unchecked")
    static <T> T cast(Object value) {
        return (T) value;
    }
}
