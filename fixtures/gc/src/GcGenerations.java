import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.lang.ref.WeakReference;
import java.lang.reflect.Array;
import java.lang.reflect.Field;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicReference;
import java.util.concurrent.atomic.AtomicReferenceArray;
import java.util.concurrent.atomic.AtomicReferenceFieldUpdater;

/** Old objects that get references to new ones, by every kind of store. */
public class GcGenerations {
    static class Box {
        Object value;
        volatile Object shared;
        Object swapped;

        Box(Object value) { this.value = value; }
    }

    static class Item implements Comparable<Item> {
        final int number;
        final String text;

        Item(int number) {
            this.number = number;
            this.text = "item " + number;
        }

        @Override public int compareTo(Item other) { return Integer.compare(number, other.number); }

        @Override public String toString() { return text; }
    }

    static final VarHandle SHARED;
    static final AtomicReferenceFieldUpdater<Box, Object> UPDATER =
        AtomicReferenceFieldUpdater.newUpdater(Box.class, Object.class, "shared");
    static {
        try {
            SHARED = MethodHandles.lookup().findVarHandle(Box.class, "shared", Object.class);
        } catch (ReflectiveOperationException e) {
            throw new ExceptionInInitializerError(e);
        }
    }

    static int seen;

    /** Overwrites what earlier calls left on the stack, which keeps objects. */
    static int deep(int n) { return n == 0 ? 0 : deep(n - 1) + 1; }

    /** Garbage of many sizes, so that freed cells are used again soon. */
    static void churn() {
        seen += deep(60);
        for (int i = 0; i < 300; i++) {
            seen += ("x" + i).length() + new int[i % 50].length + new Object[i % 20].length;
        }
    }

    static Item item(int number) { return new Item(number); }

    static void show(String what, Object value) {
        churn();
        System.out.println(what + ": " + value);
    }

    static void fields(Box[] old) throws Exception {
        Field value = Box.class.getDeclaredField("value");
        for (int i = 0; i < old.length; i++) {
            Box box = old[i];
            switch (i % 8) {
                case 0 -> box.value = item(i);
                case 1 -> box.shared = item(i);
                case 2 -> SHARED.setVolatile(box, item(i));
                case 3 -> SHARED.compareAndSet(box, box.shared, item(i));
                case 4 -> SHARED.getAndSet(box, item(i));
                case 5 -> UPDATER.set(box, item(i));
                case 6 -> UPDATER.compareAndSet(box, box.shared, item(i));
                default -> setField(value, box, i);
            }
            churn();
        }
        long sum = 0;
        for (Box box : old) {
            for (Object o : new Object[] {box.value, box.shared}) {
                if (o instanceof Item item) { sum += item.number + item.text.length(); }
            }
        }
        show("fields", sum);
    }

    // Each store is in a method of its own, whose frame is gone when the
    // collector looks.
    static void reflective(Object[] old) { Array.set(old, 5000, item(3)); }

    static void copied(Object[] old) { System.arraycopy(new Object[] {item(4), item(5), item(6)}, 0, old, 7000, 3); }

    static void checked(Object[] old) { System.arraycopy(new Item[] {item(7), item(8)}, 0, old, 9000, 2); }

    static void filled(Object[] old) { Arrays.fill(old, 100, 110, item(9)); }

    static void setField(Field field, Box box, int number) throws Exception { field.set(box, item(number)); }

    static void arrays(Object[] old, Item[] items) {
        old[0] = item(1);
        old[old.length - 1] = item(2);
        churn();
        reflective(old);
        churn();
        copied(old);
        churn();
        checked(old);
        churn();
        filled(old);
        churn();
        for (int i = 0; i < items.length; i++) { items[i] = item((i * 7919) % items.length); }
        Arrays.sort(items);
        churn();
        boolean isSorted = true;
        for (int i = 0; i < items.length; i++) { isSorted &= items[i].number == i && items[i].text.equals("item " + i); }
        Arrays.sort(items, Collections.reverseOrder());
        churn();
        for (int i = 0; i < items.length; i++) { isSorted &= items[i].number == items.length - 1 - i; }
        Item[] copy = items.clone();
        Object[] listed = Arrays.asList(copy).toArray(new Item[items.length + 10]);
        churn();
        System.out.println("arrays: " + old[0] + ", " + old[old.length - 1] + ", " + old[5000] + ", " + old[7002] + ", "
            + old[9001] + ", " + old[109] + ", " + isSorted + ", " + copy[0] + ", " + listed[1]);
        Item[][] grid = new Item[40][];
        for (int i = 0; i < grid.length; i++) {
            churn();
            grid[i] = new Item[i + 1];
            grid[i][i] = item(i);
        }
        show("grid", grid[39][39] + " " + grid[7][7]);
    }

    static void atomics(AtomicReference<Object> one, AtomicReferenceArray<Object> many) {
        one.set(item(1));
        churn();
        Object first = one.getAndSet(item(2));
        churn();
        boolean isSwapped = one.compareAndSet(one.get(), item(3));
        churn();
        one.updateAndGet(o -> List.of(o, item(4)));
        for (int i = 0; i < many.length(); i++) {
            many.set(i, item(i));
            churn();
            many.compareAndSet(i, many.get(i), item(i + 1));
        }
        show("atomics", first + " " + isSwapped + " " + one.get() + " " + many.get(many.length() - 1));
    }

    static void collections(List<Map<Object, Object>> maps, ArrayDeque<Object> deque, ConcurrentLinkedQueue<Object> queue) {
        for (int i = 0; i < 400; i++) {
            for (Map<Object, Object> map : maps) {
                map.put("key " + i % 90, item(i));
                if (i % 3 == 0) { map.remove("key " + i % 70); }
            }
            deque.addLast(item(i));
            queue.add(item(i));
            if (i % 4 != 0) { deque.pollFirst(); queue.poll(); }
            if (i % 20 == 0) { churn(); }
        }
        for (Map<Object, Object> map : maps) {
            show(map.getClass().getSimpleName(), new TreeMap<>(map).toString().hashCode() + " " + map.size());
        }
        show("queues", deque + " " + queue.peek());
    }

    static void addresses(List<Object> kept) {
        Map<Object, Integer> hashes = new IdentityHashMap<>();
        for (Object o : kept) { hashes.put(o, System.identityHashCode(o)); }
        for (int i = 0; i < 5; i++) { churn(); System.gc(); }
        int same = 0;
        for (Object o : kept) { if (hashes.get(o) == System.identityHashCode(o) && hashes.containsKey(o)) { same++; } }
        System.out.println("identity hashes: " + same);
        Object lock = kept.get(3);
        synchronized (lock) {
            churn();
            System.gc();
            synchronized (lock) { seen++; }
            System.out.println("locked: " + Thread.holdsLock(lock));
        }
        Exception failure = new IllegalStateException("outer " + kept.size(), new RuntimeException("inner " + kept.size()));
        failure.addSuppressed(new Exception("other " + kept.size()));
        churn();
        System.gc();
        churn();
        System.out.println(failure.getMessage() + ", " + failure.getCause().getMessage() + ", "
            + failure.getSuppressed()[0].getMessage());
        List<WeakReference<Object>> weak = new ArrayList<>();
        for (int i = 0; i < 50; i++) { weak.add(new WeakReference<>(kept.get(i))); }
        churn();
        System.gc();
        int alive = 0;
        for (int i = 0; i < 50; i++) { if (weak.get(i).get() == kept.get(i)) { alive++; } }
        String interned = ("interned " + kept.size()).intern();
        churn();
        System.gc();
        System.out.println("weak: " + alive + ", interned: " + (interned == ("interned " + kept.size()).intern()));
    }

    // Only the heap refers to these, and no local variable of `main`. The
    // collector always scans a new object that a frame still holds.
    static Box[] boxes;
    static Object[] array;
    static Item[] items;
    static AtomicReference<Object> one;
    static AtomicReferenceArray<Object> many;
    static List<Map<Object, Object>> maps;
    static ArrayDeque<Object> deque;
    static ConcurrentLinkedQueue<Object> queue;
    static List<Object> kept;

    static void make() {
        boxes = new Box[200];
        for (int i = 0; i < boxes.length; i++) { boxes[i] = new Box("none"); }
        array = new Object[10000];
        items = new Item[700];
        one = new AtomicReference<>();
        many = new AtomicReferenceArray<>(60);
        maps = List.of(new HashMap<>(), new LinkedHashMap<>(), new TreeMap<>(), new ConcurrentHashMap<>());
        deque = new ArrayDeque<>();
        queue = new ConcurrentLinkedQueue<>();
        kept = new ArrayList<>();
        for (int i = 0; i < 300; i++) { kept.add(new Object()); }
    }

    public static void main(String[] args) throws Exception {
        make();
        for (int round = 0; round < 3; round++) {
            seen += deep(200);
            System.gc(); // all of these are old now
            System.gc(); // and no frame has held them since they were new
            fields(boxes);
            arrays(array, items);
            atomics(one, many);
            collections(maps, deque, queue);
            addresses(kept);
        }
        System.out.println(seen);
    }
}
