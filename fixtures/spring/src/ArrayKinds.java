import java.io.Serializable;
import java.util.ArrayList;
import java.util.List;

/** Arrays of arrays are arrays of objects too. */
public class ArrayKinds {
    static void kinds(Object value) {
        System.out.println(value.getClass().getName() + " " + (value instanceof Object[]) + " "
            + (value instanceof Object[][]) + " " + (value instanceof Object[][][]) + " " + (value instanceof byte[])
            + " " + (value instanceof byte[][]) + " " + (value instanceof Cloneable[]) + " "
            + (value instanceof Serializable[][]) + " " + (value instanceof Number[]));
    }

    public static void main(String[] args) {
        kinds(new byte[2]);
        kinds(new byte[2][]);
        kinds(new byte[1][1][1]);
        kinds(new Integer[1]);
        kinds(new Integer[1][1]);
        Object[] objects = (Object[]) (Object) new int[3][];
        System.out.println(objects.length);
        System.out.println(Object[].class.isAssignableFrom(byte[][].class) + " "
            + Object[][].class.isAssignableFrom(byte[][].class) + " " + Object[].class.isInstance(new long[1][]));
        List<byte[]> list = new ArrayList<>();
        list.add(new byte[] {1, 2});
        System.out.println(list.toArray(new byte[0][])[0].length);
        try {
            objects[0] = new byte[1];
        } catch (ArrayStoreException e) {
            System.out.println(e);
        }
        try {
            System.out.println(((Object[][]) (Object) new byte[1][]).length);
        } catch (ClassCastException e) {
            System.out.println("not an array of arrays of objects");
        }
    }
}
