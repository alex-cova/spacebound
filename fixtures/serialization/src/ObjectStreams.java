import java.io.*;
import java.util.*;

/** Basic ObjectOutputStream/ObjectInputStream round-trips. */
public class ObjectStreams {
    static class Base implements Serializable {
        int base;
    }

    static class Node extends Base {
        String name;
        Node next;
        transient int skipped = 99;
        static int staticSkipped = 7;
        int[] numbers;
        List<String> tags;

        Node() {
        }

        Node(String name, int base) {
            this.name = name;
            this.base = base;
            this.numbers = new int[] {base, base + 1};
            this.tags = new ArrayList<>(List.of(name + "1", name + "2"));
        }
    }

    static class PlainBase {
        int baseFromCtor;
        static int ctorCalls;

        PlainBase() {
            baseFromCtor = 41;
            ctorCalls++;
        }
    }

    static class DeserializedChild extends PlainBase implements Serializable {
        int own;
        transient int transientState = 77;

        DeserializedChild(int own) {
            this.own = own;
            this.transientState = 123;
        }
    }

    enum Color { RED, GREEN, BLUE }

    static Object roundTrip(Object value) throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            out.writeObject(value);
        }
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(bytes.toByteArray()))) {
            return in.readObject();
        }
    }

    static void values() throws Exception {
        Object[] inputs = {
            null, "hello", "", "héllo\u0000world", 42, -7, 1234567890123L, true, false,
            (byte) -5, (short) 300, 'Z', 1.5f, -2.25d,
            new byte[] {1, -2, 127}, new boolean[] {true, false}, new char[] {'a', '€'},
            new short[] {1, -2}, new int[] {3, -4, 5}, new long[] {6L, -7L},
            new float[] {1.5f, -0.0f}, new double[] {2.5, Double.NaN},
            new String[] {"x", null, "y"}, Color.BLUE,
        };
        for (Object input : inputs) {
            Object output = roundTrip(input);
            if (input instanceof Object[]) {
                System.out.println("array:" + Arrays.toString((Object[]) output));
            } else if (input instanceof byte[]) {
                System.out.println("bytes:" + Arrays.toString((byte[]) output));
            } else if (input instanceof boolean[]) {
                System.out.println("booleans:" + Arrays.toString((boolean[]) output));
            } else if (input instanceof char[]) {
                System.out.println("chars:" + Arrays.toString((char[]) output));
            } else if (input instanceof short[]) {
                System.out.println("shorts:" + Arrays.toString((short[]) output));
            } else if (input instanceof int[]) {
                System.out.println("ints:" + Arrays.toString((int[]) output));
            } else if (input instanceof long[]) {
                System.out.println("longs:" + Arrays.toString((long[]) output));
            } else if (input instanceof float[]) {
                System.out.println("floats:" + Arrays.toString((float[]) output));
            } else if (input instanceof double[]) {
                System.out.println("doubles:" + Arrays.toString((double[]) output));
            } else {
                System.out.println("value:" + output + " kind:" + (output == null ? "null" : output.getClass().getSimpleName()));
            }
        }
    }

    static void collections() throws Exception {
        ArrayList<String> list = new ArrayList<>(List.of("a", "b"));
        list.add(null);
        System.out.println("list:" + roundTrip(list));
        System.out.println("linked:" + roundTrip(new LinkedList<>(List.of(1, 2, 3))));
        LinkedHashMap<String, Integer> linked = new LinkedHashMap<>();
        linked.put("z", 1);
        linked.put("a", 2);
        System.out.println("lmap:" + roundTrip(linked));
        HashMap<String, Integer> map = new HashMap<>();
        map.put("x", 10);
        map.put("y", 20);
        Map<?, ?> copied = (Map<?, ?>) roundTrip(map);
        System.out.println("map:" + copied.size() + ":" + copied.get("x") + ":" + copied.get("y"));
        TreeMap<Integer, String> tree = new TreeMap<>();
        tree.put(2, "two");
        tree.put(1, "one");
        System.out.println("tree:" + roundTrip(tree));
        System.out.println("set:" + new TreeSet<>((Set<?>) roundTrip(new HashSet<>(List.of("b", "a", "c")))));
        System.out.println("lset:" + roundTrip(new LinkedHashSet<>(List.of("q", "p"))));
        System.out.println("tset:" + roundTrip(new TreeSet<>(List.of(3, 1, 2))));
    }

    static void objects() throws Exception {
        Node node = new Node("first", 5);
        node.next = new Node("second", 8);
        Node back = (Node) roundTrip(node);
        System.out.println("node:" + back.name + " " + back.base + " " + back.next.name + " "
                + back.next.base + " " + Arrays.toString(back.next.numbers) + " " + back.next.tags
                + " " + back.skipped + " " + back.next.skipped + " " + Node.staticSkipped);
        // Shared reference and cycle stay shared.
        Node cycle = new Node("cycle", 1);
        cycle.next = cycle;
        Node copy = (Node) roundTrip(cycle);
        System.out.println("cycle:" + (copy.next == copy) + " " + copy.name);
        List<Object> shared = new ArrayList<>();
        Object marker = new Node("shared", 2);
        shared.add(marker);
        shared.add(marker);
        List<?> sharedCopy = (List<?>) roundTrip(shared);
        System.out.println("shared:" + (sharedCopy.get(0) == sharedCopy.get(1)));
    }

    static void creation() throws Exception {
        DeserializedChild before = new DeserializedChild(9);
        int started = PlainBase.ctorCalls;
        DeserializedChild after = (DeserializedChild) roundTrip(before);
        System.out.println("child:" + after.baseFromCtor + " " + after.own + " "
                + after.transientState + " " + (PlainBase.ctorCalls - started));
        System.out.println("before:" + before.baseFromCtor + " " + before.own + " " + before.transientState);
    }

    static void primitives() throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            out.writeBoolean(true);
            out.writeByte(7);
            out.writeShort(-300);
            out.writeChar('Q');
            out.writeInt(123456);
            out.writeLong(-9876543210L);
            out.writeFloat(1.25f);
            out.writeDouble(-2.5);
            out.writeUTF("utf-é");
            out.writeBytes("AB");
            out.writeChars("CD");
            out.writeObject("tail");
            out.flush();
        }
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(bytes.toByteArray()))) {
            System.out.println(in.readBoolean() + " " + in.readByte() + " " + in.readShort() + " " + in.readChar()
                    + " " + in.readInt() + " " + in.readLong() + " " + in.readFloat() + " " + in.readDouble()
                    + " " + in.readUTF() + " " + (char) in.readByte() + (char) in.readByte()
                    + " " + in.readChar() + in.readChar() + " " + in.readObject());
        }
    }

    static void errors() throws Exception {
        try (ObjectOutputStream out = new ObjectOutputStream(new ByteArrayOutputStream())) {
            out.writeObject(new Object());
        } catch (NotSerializableException e) {
            System.out.println("not-serializable:" + e.getMessage());
        }
        try {
            new ObjectInputStream(new ByteArrayInputStream(new byte[] {1, 2, 3, 4}));
        } catch (StreamCorruptedException e) {
            System.out.println("bad-header:" + e.getClass().getSimpleName());
        }
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            out.writeObject("truncated");
        }
        byte[] all = bytes.toByteArray();
        byte[] cut = Arrays.copyOf(all, all.length - 2);
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(cut))) {
            in.readObject();
        } catch (EOFException e) {
            System.out.println("truncated:" + e.getClass().getSimpleName());
        }
    }

    static void variants() throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            out.writeObject("first");
            out.reset();
            out.writeObject("second");
        }
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(bytes.toByteArray()))) {
            System.out.println("reset:" + in.readObject() + " " + in.readObject());
        }
        ByteArrayOutputStream header = new ByteArrayOutputStream();
        byte[] raw = {'a', '\r', '\n', 'b', '\n', 'c', '\r', 'd'};
        try (ObjectOutputStream out = new ObjectOutputStream(header)) {
            out.write(raw);
        }
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(header.toByteArray()))) {
            System.out.println("lines:" + in.readLine() + "|" + in.readLine() + "|" + in.readLine()
                    + "|" + in.readLine());
        }
        ByteArrayOutputStream protocol = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(protocol)) {
            out.useProtocolVersion(ObjectStreamConstants.PROTOCOL_VERSION_2);
            out.writeObject("v2");
        }
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(protocol.toByteArray()))) {
            System.out.println("protocol:" + in.readObject());
        }
    }

    static void descriptors() {
        ObjectStreamClass node = ObjectStreamClass.lookup(Node.class);
        ObjectStreamClass any = ObjectStreamClass.lookupAny(Object.class);
        System.out.println("osclass:" + (ObjectStreamClass.lookup(Object.class) == null) + " "
                + node.getName() + " " + (node.forClass() == Node.class) + " "
                + any.getName() + " " + (any.forClass() == Object.class) + " " + node.getFields().length);
    }

    public static void main(String[] args) throws Exception {
        values();
        collections();
        objects();
        creation();
        primitives();
        errors();
        variants();
        descriptors();
    }
}
