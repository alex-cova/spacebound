package shop;

import codec.Codec;
import codec.Codecs;
import java.util.Iterator;
import java.util.NoSuchElementException;
import java.util.ServiceConfigurationError;
import java.util.ServiceLoader;
import java.util.function.Supplier;
import java.util.stream.Collectors;

/** Providers that files of the inputs name. */
public class Services {
    /** Provides an interface of the JDK. */
    public static class Text implements Supplier<Object> {
        @Override
        public Object get() {
            return "text";
        }
    }

    public static void main(String[] args) {
        for (Codec codec : Codecs.all()) {
            System.out.println(codec.name() + " " + codec.encode("abc"));
        }
        objects();
        types();
        errors();
        others();
    }

    private static void objects() {
        ServiceLoader<Codec> loader = ServiceLoader.load(Codec.class, Services.class.getClassLoader());
        System.out.println(loader);
        Codec first = loader.iterator().next();
        first.encode("x");
        // A loader keeps the objects it made until it is told to start again.
        System.out.println(loader.iterator().next() == first);
        System.out.println(first.name());
        System.out.println(loader.findFirst().get() == first);
        loader.reload();
        System.out.println(loader.iterator().next() == first);
        System.out.println(ServiceLoader.load(Codec.class, null).findFirst().isPresent());
        System.out.println(ServiceLoader.loadInstalled(Codec.class).findFirst().isPresent());
    }

    private static void types() {
        System.out.println(ServiceLoader.load(Codec.class).stream()
            .map(provider -> provider.type().getName())
            .collect(Collectors.joining(", ")));
        ServiceLoader.load(Codec.class).stream()
            .filter(provider -> provider.type() == Doubling.class)
            .forEach(provider -> System.out.println(provider.get().encode("ab")));
    }

    private static void errors() {
        show(Task.class);
        show(Broken.class);
        Iterator<Unused> none = ServiceLoader.load(Unused.class).iterator();
        System.out.println(none.hasNext());
        try {
            none.next();
        } catch (NoSuchElementException e) {
            System.out.println(e);
        }
        try {
            ServiceLoader.load((Class<?>) null);
        } catch (NullPointerException e) {
            System.out.println(e.getMessage());
        }
    }

    private static void show(Class<?> service) {
        Iterator<?> found = ServiceLoader.load(service).iterator();
        while (true) {
            try {
                if (!found.hasNext()) {
                    return;
                }
                Object provider = found.next();
                System.out.println(provider instanceof Task task ? task.result() : provider);
            } catch (ServiceConfigurationError e) {
                // Without the path of the file.
                String message = e.getMessage().replaceAll("file:.*/META-INF", "META-INF");
                System.out.println(message + ", caused by " + e.getCause());
            }
        }
    }

    private static void others() {
        for (Supplier<?> supplier : ServiceLoader.load(Supplier.class)) {
            System.out.println(supplier.get());
        }
    }
}
