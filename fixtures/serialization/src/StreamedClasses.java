import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.Externalizable;
import java.io.IOException;
import java.io.InvalidObjectException;
import java.io.NotSerializableException;
import java.io.ObjectInput;
import java.io.ObjectInputStream;
import java.io.ObjectOutput;
import java.io.ObjectOutputStream;
import java.io.ObjectStreamClass;
import java.io.ObjectStreamField;
import java.io.Serializable;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Date;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.UUID;

/** Writes objects to a stream, byte for byte as the JVM, and reads them back. */
public class StreamedClasses {
    enum Size { SMALL, LARGE { @Override String label() { return "big"; } }; String label() { return "small"; } }

    /** Not serializable, so its constructor runs when a Shirt is read. */
    static class Thing {
        String origin;

        Thing() {
            origin = "made by Thing()";
        }
    }

    static class Shirt extends Thing implements Serializable {
        private static final long serialVersionUID = 42;
        int price = 5;
        long code = 1L << 40;
        byte tag = -3;
        short shelf = -300;
        char mark = '\u00e9';
        boolean clean = true;
        float weight = 0.25f;
        double height = -1.5;
        Size size = Size.LARGE;
        transient String secret = "hidden";
        int[] numbers = {1, -2};
        String[][] words = {{"a"}, null, {}};
        Object self;
    }

    /** Has no number, so the JVM computes one from its members. */
    static class Plain implements Serializable, Comparable<Plain> {
        static int made;
        protected String name;
        private int secret = 7;
        public transient int skipped;

        static {
            made = 1;
        }

        Plain(String name) {
            this.name = name;
        }

        public synchronized int compareTo(Plain other) {
            return name.compareTo(other.name);
        }

        private void unused() {
        }

        protected static long never(int a, String[] b) throws IOException {
            return a;
        }
    }

    static class Own implements Serializable {
        private static final ObjectStreamField[] serialPersistentFields = {
            new ObjectStreamField("text", String.class), new ObjectStreamField("count", Integer.TYPE)};
        private transient StringBuilder text = new StringBuilder("own");

        private void writeObject(ObjectOutputStream out) throws IOException {
            ObjectOutputStream.PutField fields = out.putFields();
            fields.put("text", text.toString());
            fields.put("count", text.length());
            out.writeFields();
            out.writeUTF("more");
        }

        private void readObject(ObjectInputStream in) throws IOException, ClassNotFoundException {
            ObjectInputStream.GetField fields = in.readFields();
            text = new StringBuilder((String) fields.get("text", null)).append(fields.get("count", 0)).append(in.readUTF());
        }
    }

    static class One implements Serializable {
        static final One ONLY = new One();

        private Object readResolve() {
            return ONLY;
        }
    }

    static class Swapped implements Serializable {
        final int value;

        Swapped(int value) {
            this.value = value;
        }

        private Object writeReplace() {
            return new Proxy(value * 2);
        }

        private record Proxy(int doubled) implements Serializable {
            private Object readResolve() {
                return new Swapped(doubled / 2);
            }
        }
    }

    public static class Outer implements Externalizable {
        String text;

        public Outer() {
            text = "new";
        }

        @Override
        public void writeExternal(ObjectOutput out) throws IOException {
            out.writeObject(text + "!");
        }

        @Override
        public void readExternal(ObjectInput in) throws IOException, ClassNotFoundException {
            text += in.readObject();
        }
    }

    static class Failed extends RuntimeException {
        private static final long serialVersionUID = 5;
        final int code;

        Failed(String message, int code) {
            super(message);
            this.code = code;
        }
    }

    record Point(int x, String label, List<Integer> more) implements Serializable {
        Point {
            if (x < 0) {
                throw new IllegalArgumentException("negative");
            }
        }
    }

    static class Checked implements Serializable {
        int value = -1;

        private void readObject(ObjectInputStream in) throws IOException, ClassNotFoundException {
            in.defaultReadObject();
            if (value < 0) {
                throw new InvalidObjectException("value " + value);
            }
        }
    }

    static byte[] write(Object... values) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            for (Object value : values) {
                out.writeObject(value);
            }
        }
        return bytes.toByteArray();
    }

    @SuppressWarnings("unchecked")
    static <T> T copy(T value) throws IOException, ClassNotFoundException {
        byte[] bytes = write(value);
        System.out.println(bytes.length + " " + HexFormat.of().formatHex(bytes));
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(bytes))) {
            return (T) in.readObject();
        }
    }

    public static void main(String[] args) throws Exception {
        Shirt shirt = new Shirt();
        shirt.origin = "changed";
        shirt.self = shirt;
        Shirt read = copy(shirt);
        System.out.println(read.origin + " " + read.price + " " + read.code + " " + read.tag + " " + read.shelf + " "
                + (int) read.mark + " " + read.clean + " " + read.weight + " " + read.height + " " + read.size.label()
                + " " + read.secret + " " + Arrays.toString(read.numbers) + " " + Arrays.deepToString(read.words) + " "
                + (read.self == read) + " " + (read.size == Size.LARGE));
        Plain plain = copy(new Plain("plain"));
        System.out.println(plain.name + plain.secret);
        System.out.println(ObjectStreamClass.lookup(Plain.class) + " " + ObjectStreamClass.lookup(Point.class)
                + " " + ObjectStreamClass.lookup(Size.class) + " " + ObjectStreamClass.lookup(Thing.class) + " "
                + ObjectStreamClass.lookupAny(Thing.class) + " " + ObjectStreamClass.lookup(Plain[].class)
                + " " + ObjectStreamClass.lookup(long[][].class));
        System.out.println(copy(new Own()).text);
        System.out.println(copy(One.ONLY) == One.ONLY);
        System.out.println(copy(new Swapped(21)).value);
        System.out.println(copy(new Outer()).text);
        System.out.println(copy(new Point(3, "p", List.of(1, 2, 3))));
        System.out.println(copy(new ArrayList<>(Arrays.asList((byte) -1, (short) -2, 'c', 4, 5L, 6f, 7d, true, null))));
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("map", new HashMap<>(Map.of("k", 1)));
        map.put("tree", new TreeMap<>(Map.of("b", 2, "a", 1)));
        map.put("big", new BigDecimal("12.50"));
        map.put("integer", new BigInteger("-123456789012345678901"));
        map.put("date", LocalDate.of(2024, 2, 29));
        map.put("old", new Date(0).getTime());
        map.put("uuid", new UUID(1, 2));
        map.put("enum", new EnumMap<>(Map.of(Size.SMALL, "s")));
        map.put("class", String.class);
        System.out.println(copy(map));
        try {
            write(new Object[] {new Thing()});
        } catch (NotSerializableException e) {
            System.out.println(e.getMessage());
        }
        try {
            copy(new Checked());
        } catch (InvalidObjectException e) {
            System.out.println(e.getMessage());
        }
        Failed failed = new Failed("failed", 7);
        failed.initCause(new IOException("cause"));
        failed.addSuppressed(new IllegalStateException("suppressed"));
        Failed failedCopy = copy(failed);
        System.out.println(failedCopy + " " + failedCopy.code + " " + failedCopy.getCause() + " "
                + Arrays.toString(failedCopy.getSuppressed()) + " "
                + Arrays.equals(failed.getStackTrace(), failedCopy.getStackTrace()));
        Exception plainCopy = copy(new Exception());
        System.out.println(plainCopy.getMessage() + " " + plainCopy.getCause() + " " + plainCopy.getSuppressed().length);
        plainCopy.initCause(failed);
        System.out.println(plainCopy.getCause().getMessage());
        byte[] whole = write(new Point(3, "p", null));
        byte[] bytes = Arrays.copyOf(whole, whole.length - 3);
        try {
            new ObjectInputStream(new ByteArrayInputStream(bytes)).readObject();
        } catch (IOException e) {
            System.out.println(e.getClass().getName() + " " + e.getMessage());
        }
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(write("one", 2)))) {
            in.setObjectInputFilter(info -> info.serialClass() == Integer.class
                    ? java.io.ObjectInputFilter.Status.REJECTED : java.io.ObjectInputFilter.Status.UNDECIDED);
            System.out.println(in.readObject());
            in.readObject();
        } catch (java.io.InvalidClassException e) {
            System.out.println(e.getMessage());
        }
    }
}
