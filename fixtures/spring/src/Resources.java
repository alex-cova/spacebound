import java.io.BufferedReader;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.URI;
import java.net.URL;
import java.net.URLConnection;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Enumeration;
import java.util.List;
import java.util.Properties;
import java.util.stream.Stream;

/** Reads files next to the classes, in a directory or a jar. */
public class Resources {
    static class Nested {}

    static class Quiet extends ClassLoader {
        Quiet(ClassLoader parent) {
            super(parent);
        }
    }

    static String text(InputStream stream) throws IOException {
        if (stream == null) {
            return "null";
        }
        try (stream) {
            return new String(stream.readAllBytes(), StandardCharsets.UTF_8).replace("\n", "|");
        }
    }

    static void streams() throws IOException {
        ClassLoader app = Resources.class.getClassLoader();
        System.out.println(text(app.getResourceAsStream("templates/list.txt")));
        System.out.println(text(app.getResourceAsStream("empty.txt")).isEmpty());
        System.out.println(text(app.getResourceAsStream("missing.txt")));
        System.out.println(text(app.getResourceAsStream("/empty.txt")));
        System.out.println(text(Resources.class.getResourceAsStream("/templates/a letter.txt")));
        System.out.println(text(Resources.class.getResourceAsStream("templates/a letter.txt")));
        System.out.println(text(Nested[].class.getResourceAsStream("templates/list.txt")));
        System.out.println(text(ClassLoader.getSystemResourceAsStream("templates/list.txt")));
        System.out.println(text(new Quiet(app).getResourceAsStream("templates/list.txt")));
        try (InputStream stream = Resources.class.getResourceAsStream("Resources.class")) {
            byte[] start = stream.readNBytes(4);
            System.out.println(Arrays.toString(start));
        }
        try {
            app.getResource(null);
        } catch (NullPointerException e) {
            System.out.println("null name");
        }
        try {
            Resources.class.getResourceAsStream(null);
        } catch (NullPointerException e) {
            System.out.println("null name");
        }
    }

    static void properties() throws IOException {
        Properties properties = new Properties();
        try (InputStream stream = Resources.class.getResourceAsStream("config/app.properties")) {
            properties.load(stream);
        }
        System.out.println(properties.getProperty("name") + " " + properties.getProperty("city"));
        URL url = Resources.class.getResource("/templates/list.txt");
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(url.openStream()))) {
            System.out.println(reader.readLine() + " " + reader.readLine() + " " + reader.readLine());
        }
        URLConnection connection = url.openConnection();
        connection.setUseCaches(false);
        System.out.println(connection.getContentLength());
        System.out.println(text(connection.getInputStream()));
        URL sibling = new URL(url, "a%20letter.txt");
        System.out.println(text(sibling.openStream()));
    }

    static void urls() throws IOException {
        ClassLoader app = Resources.class.getClassLoader();
        for (String name : List.of("templates/a letter.txt", "templates", "templates/", "missing.txt")) {
            URL url = app.getResource(name);
            System.out.println(name + ": " + (url == null ? "null" : url.toString().substring(
                    url.toString().indexOf("templates"))));
            Enumeration<URL> all = app.getResources(name);
            System.out.println(Collections.list(all).size());
        }
    }

    static void files() throws Exception {
        // A jar has no root.
        if (Resources.class.getResource("/") == null) {
            return;
        }
        URL url = Resources.class.getResource("/templates");
        File directory = new File(url.toURI());
        System.out.println(directory.isDirectory() + " " + directory.isFile() + " " + directory.canRead());
        String[] names = directory.list();
        Arrays.sort(names);
        System.out.println(Arrays.toString(names));
        File letter = new File(directory, "a letter.txt");
        System.out.println(letter.exists() + " " + letter.isFile() + " " + letter.length() + " " + letter.getName());
        System.out.println(new File(directory, "none").exists());
        Path path = Paths.get(url.toURI());
        System.out.println(Files.readString(path.resolve("list.txt")).length());
        System.out.println(Files.readAllLines(path.resolve("a letter.txt")));
        System.out.println(Files.size(path.resolve("a letter.txt")) + " " + Files.exists(path.resolve("none")));
        System.out.println(path.toRealPath().getFileName());
        List<String> found = new ArrayList<>();
        try (Stream<Path> paths = Files.list(path)) {
            for (Object each : paths.toArray()) {
                found.add(((Path) each).getFileName().toString());
            }
        }
        Collections.sort(found);
        System.out.println(found);
        URI root = Resources.class.getResource("/").toURI();
        System.out.println(new File(new File(root), "empty.txt").isFile() + " " + root.getPath().endsWith("/"));
    }

    public static void main(String[] args) throws Exception {
        streams();
        properties();
        urls();
        files();
    }
}
