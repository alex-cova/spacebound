package probe;
import java.io.*;
import java.net.URL;
import java.util.*;
public class Main {
    public interface Named { String name(); }
    static String text(InputStream in) throws IOException { try (in) { return new String(in.readAllBytes()).trim(); } }
    public static void main(String[] args) throws Exception {
        ClassLoader loader = Main.class.getClassLoader();
        System.out.println("class " + dup.Which.name());
        System.out.println("own " + own.Both.name());
        System.out.println("resource " + text(loader.getResourceAsStream("dup/which.txt")));
        System.out.println("own resource " + text(loader.getResourceAsStream("own/which.txt")));
        for (URL url : Collections.list(loader.getResources("dup/which.txt"))) System.out.println("  " + text(url.openStream()));
        for (Named named : ServiceLoader.load(Named.class)) System.out.println("service " + named.name());
        System.out.println("release " + mr.Version.value() + " " + new mr.Holder().value());
        System.out.println("release resource " + text(loader.getResourceAsStream("mr/version.txt")));
        // The names are made while running, so only the library's metadata keeps the classes.
        System.out.println("metadata " + Class.forName(String.join(".", "hidden", "Reached")).getDeclaredConstructor().newInstance());
        var sent = Class.forName(String.join(".", "hidden", "Sent"));
        System.out.println("serializable " + ObjectStreamClass.lookup(sent).getSerialVersionUID());
    }
}
