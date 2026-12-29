// Heap bytes per object, measured as the change of
// Runtime.totalMemory() - freeMemory() across System.gc() while N objects of
// one shape are kept in an array. Usage: HeaderSize <N>
// On Spacebound, used memory after System.gc() is the bytes of the cells that
// survived (size-class rounding included, chunk headers excluded).
public class HeaderSize {
    static final class Int1 { int a; }
    static final class Long1 { long a; }
    static final class Ref1 { Object a; }
    static final class Ref2 { Object a, b; }
    static final class Node4 { int hash; Object key, value, next; } // the shape of HashMap.Node
    static final class Mixed { byte a; long b; byte c; long d; } // declaration order costs padding

    static long used() {
        Runtime rt = Runtime.getRuntime();
        System.gc();
        System.gc();
        return rt.totalMemory() - rt.freeMemory();
    }

    static Object make(int shape, int i) {
        switch (shape) {
            case 0: return new Object();
            case 1: return new Int1();
            case 2: return new Long1();
            case 3: return new Ref1();
            case 4: return new Ref2();
            case 5: return new Node4();
            case 6: return new Mixed();
            case 7: return Integer.valueOf(100_000 + i);
            case 8: return "" + (10_000 + i % 90_000);
            case 9: return new int[0];
            case 10: return new int[4];
            case 11: return new byte[5];
            default: return new Object[2];
        }
    }

    public static void main(String[] args) {
        int n = args.length > 0 ? Integer.parseInt(args[0]) : 1_000_000;
        String[] names = {"Object", "Int1", "Long1", "Ref1", "Ref2", "Node4", "Mixed_b_l_b_l", "Integer",
            "String_5chars", "int0", "int4", "byte5", "Object2"};
        Object[] holder = new Object[n];
        for (int shape = 0; shape < names.length; shape++) {
            long before = used();
            for (int i = 0; i < n; i++) holder[i] = make(shape, i);
            long after = used();
            System.out.println("case=" + names[shape] + " bytes_per_object="
                    + String.format("%.2f", (after - before) / (double) n) + " sample=" + (holder[n - 1] != null));
            for (int i = 0; i < n; i++) holder[i] = null;
        }
        // Identity hash: how many distinct values the low 4 bits take.
        int[] low = new int[16];
        for (int i = 0; i < 4096; i++) low[System.identityHashCode(holder[i] = new Object()) & 15]++;
        int distinct = 0;
        for (int c : low) if (c > 0) distinct++;
        System.out.println("case=identity_hash low4_distinct_values=" + distinct + " of_16 zero_low4=" + low[0]);
    }
}
