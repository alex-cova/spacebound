import java.io.IOException;
import java.lang.reflect.Constructor;
import java.lang.reflect.Executable;
import java.lang.reflect.Method;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.Map;

/** What methods and constructors say of themselves, with their type parameters. */
public class GenericTexts {
    interface Shapes<T> {
        T one(List<? extends T> of);

        default <E extends Exception & Runnable> void maybe(Map<String, ? super T>[] maps, E error) throws E, IOException {
        }

        static int[] numbers(int... from) {
            return from;
        }
    }

    abstract static class Box<T extends Comparable<T>> implements Shapes<T> {
        protected <N extends Number> Box(T value, N number, String... names) throws IOException {
        }

        private Box() {
        }

        public final synchronized strictfp Map.Entry<String, T[]> entry(long a, double[][] b) {
            return null;
        }
    }

    static void show(Executable[] all) {
        Arrays.sort(all, Comparator.comparing(Executable::toString));
        for (Executable each : all) {
            System.out.println(each.toGenericString());
        }
    }

    public static void main(String[] args) throws Exception {
        show(Shapes.class.getDeclaredMethods());
        show(Box.class.getDeclaredConstructors());
        Method entry = Box.class.getMethod("entry", long.class, double[][].class);
        System.out.println(entry.toGenericString());
        Constructor<?> made = Box.class.getDeclaredConstructor();
        System.out.println(made.toGenericString());
    }
}
