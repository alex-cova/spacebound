import java.lang.reflect.Array;
import java.nio.file.CopyOption;
import java.nio.file.OpenOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.FileAttribute;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.stream.Stream;

/** The types of arrays whose elements are of types of the JDK. */
public class ArrayTypes {
    static void show(Object array) {
        Class<?> type = array.getClass();
        System.out.println(type.getName() + " " + type.getComponentType() + " " + Array.getLength(array) + " "
                + (array instanceof Object[]) + " " + type.getInterfaces().length);
    }

    public static void main(String[] args) {
        Object[] arrays = {
            new OpenOption[1], new CopyOption[2], new FileAttribute<?>[0], new Path[1], new StandardOpenOption[1], new Comparable<?>[1],
            new Runnable[1], new Map.Entry<?, ?>[1], new Class<?>[1][2], new OpenOption[1][1], new int[2][3], new String[0]
        };
        for (Object array : arrays) show(array);
        List<OpenOption> options = List.of(StandardOpenOption.READ, StandardOpenOption.WRITE);
        show(options.toArray(new OpenOption[0]));
        show(options.toArray(OpenOption[]::new));
        show(options.stream().toArray(OpenOption[]::new));
        show(Arrays.copyOf(new OpenOption[0], 3));
        show(Stream.of(options).flatMap(List::stream).toArray());
    }
}
