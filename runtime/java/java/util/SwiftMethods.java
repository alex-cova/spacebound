package java.util;

/**
 * What a Swift app does with any object, and with collections. <code>spacebound swift</code> exports those of these
 * methods that the types of a library call for.
 */
final class SwiftMethods {
    static String text(Object object) {
        return object.toString();
    }

    static boolean equal(Object object, Object other) {
        return object.equals(other);
    }

    static int hash(Object object) {
        return object.hashCode();
    }

    static Object[] elements(Iterable<?> from) {
        if (from instanceof Collection<?> all) return all.toArray();
        ArrayList<Object> elements = new ArrayList<>();
        for (Object element : from) elements.add(element);
        return elements.toArray();
    }

    /** The keys and the values, in turn. */
    static Object[] entries(Map<?, ?> from) {
        ArrayList<Object> entries = new ArrayList<>(2 * from.size());
        for (Map.Entry<?, ?> entry : from.entrySet()) {
            entries.add(entry.getKey());
            entries.add(entry.getValue());
        }
        return entries.toArray();
    }

    static List<Object> list(Object[] elements) {
        ArrayList<Object> list = new ArrayList<>(elements.length);
        for (Object element : elements) list.add(element);
        return list;
    }

    static Set<Object> set(Object[] elements) {
        LinkedHashSet<Object> set = LinkedHashSet.newLinkedHashSet(elements.length);
        for (Object element : elements) set.add(element);
        return set;
    }

    static Map<Object, Object> map(Object[] entries) {
        LinkedHashMap<Object, Object> map = LinkedHashMap.newLinkedHashMap(entries.length / 2);
        for (int i = 0; i < entries.length; i += 2) map.put(entries[i], entries[i + 1]);
        return map;
    }
}
