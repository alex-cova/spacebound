/** What the message of a NullPointerException says about the null: also where values come together, and after writes. */
public class NullCauses {
    int[] numbers;
    NullCauses next;
    String name;
    static NullCauses first;
    static String[][] table = {{null}, null};

    static NullCauses find(int i, String key) {
        return null;
    }

    interface Call {
        Object run();
    }

    static void attempt(Call call) {
        try {
            System.out.println(call.run());
        } catch (NullPointerException e) {
            System.out.println(e.getMessage());
        }
    }

    static int parameter(long wide, String text) {
        return text.length();
    }

    static int written(long wide, String text) {
        if (wide > 0) {
            text = null;
        }
        return text.length();
    }

    static int writtenLater(String text, int n) {
        int sum = 0;
        for (int i = 0; i < n; i++) {
            sum += text.length();
            text = null;
        }
        return sum;
    }

    static int inHandler(String text) {
        try {
            text = null;
            throw new IllegalStateException();
        } catch (IllegalStateException e) {
            return text.length();
        }
    }

    static int chosen(boolean which, String a, String b) {
        return (which ? a : b).length();
    }

    static int sameSource(boolean which, String a) {
        return find(which ? 1 : 2, a).name.length();
    }

    static int local(int i) {
        String text = i > 0 ? null : "a";
        String other = text;
        return other.length();
    }

    static int element(int i, int j) {
        return table[i][j + 1 - 1].length() + table[1][j].length();
    }

    static int elements(String[] texts, int i) {
        return texts[i].length();
    }

    static int constantIndex() {
        return table[0][0].length();
    }

    static void store(int[] numbers, int i) {
        numbers[i + 1] = numbers.length;
    }

    static void increase(NullCauses object) {
        object.next.numbers[3]++;
    }

    static int deep(NullCauses a) {
        a.next = new NullCauses();
        a.next.next = new NullCauses();
        a.next.next.next = new NullCauses();
        a.next.next.next.next = new NullCauses();
        a.next.next.next.next.next = new NullCauses();
        return a.next.next.next.next.next.name.length();
    }

    int own() {
        return next.name.length();
    }

    static void lock(Object lock) {
        synchronized (lock) {
            System.out.println("locked");
        }
    }

    static int unboxed(Integer number) {
        return number + 1;
    }

    public static void main(String[] args) {
        attempt(() -> parameter(1, null));
        attempt(() -> written(1, "a"));
        attempt(() -> written(0, null));
        attempt(() -> writtenLater("abc", 3));
        attempt(() -> inHandler("a"));
        attempt(() -> chosen(true, null, null));
        attempt(() -> sameSource(true, null));
        attempt(() -> local(1));
        attempt(() -> element(0, 0));
        attempt(() -> element(1, 0));
        attempt(() -> elements(new String[2], 1));
        attempt(() -> elements(null, 1));
        attempt(() -> constantIndex());
        attempt(() -> ((String) null).length());
        attempt(() -> first.name);
        attempt(() -> first.next.name);
        attempt(() -> first.name = "a");
        attempt(() -> find(1, "a").name.length());
        attempt(() -> find(1, "a").numbers[2]);
        attempt(() -> new NullCauses().numbers.length);
        attempt(() -> new NullCauses().numbers[1]);
        attempt(() -> new NullCauses().own());
        attempt(() -> deep(new NullCauses()));
        attempt(() -> unboxed(null));
        attempt(() -> {
            store(null, 1);
            return null;
        });
        attempt(() -> {
            increase(new NullCauses());
            return null;
        });
        attempt(() -> {
            lock(null);
            return null;
        });
        attempt(() -> {
            RuntimeException none = null;
            throw none;
        });
        attempt(() -> {
            long[][] numbers = new long[2][];
            int i = 0;
            return ++numbers[i][i++];
        });
        attempt(() -> {
            Object[] all = {1, null};
            Object last = null;
            for (Object one : all) last = one.toString();
            return last;
        });
        // In a class of the JDK.
        attempt(() -> "a".compareTo(null));
        attempt(() -> new java.util.ArrayDeque<>(java.util.List.of()).addAll(null));
        attempt(() -> new java.util.concurrent.ConcurrentSkipListMap<String, String>().put("a", null));
    }
}
