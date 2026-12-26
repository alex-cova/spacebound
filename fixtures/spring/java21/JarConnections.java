import java.io.FileNotFoundException;
import java.io.InputStream;
import java.net.JarURLConnection;
import java.net.URI;
import java.net.URL;
import java.net.URLClassLoader;
import java.net.URLConnection;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Collections;
import java.util.jar.Attributes;
import java.util.jar.JarEntry;
import java.util.jar.JarOutputStream;
import java.util.jar.Manifest;

/** Jars read through addresses, and class loaders with a path of their own. */
public class JarConnections {
    static String base;

    static String text(InputStream in) throws Exception {
        try (in) {
            return new String(in.readAllBytes(), StandardCharsets.UTF_8);
        }
    }

    static String shown(Object url) {
        return String.valueOf(url).replace(base, "BASE");
    }

    static void entry(JarOutputStream out, String name, String text) throws Exception {
        JarEntry entry = new JarEntry(name);
        entry.setTime(1_600_000_000_000L);
        out.putNextEntry(entry);
        out.write(text.getBytes(StandardCharsets.UTF_8));
        out.closeEntry();
    }

    static Path jar(Path directory) throws Exception {
        Path jar = directory.resolve("made.jar");
        Manifest manifest = new Manifest();
        manifest.getMainAttributes().put(Attributes.Name.MANIFEST_VERSION, "1.0");
        manifest.getMainAttributes().put(Attributes.Name.IMPLEMENTATION_TITLE, "Made");
        Attributes special = new Attributes();
        special.putValue("Color", "green");
        manifest.getEntries().put("data/one.txt", special);
        try (JarOutputStream out = new JarOutputStream(Files.newOutputStream(jar), manifest)) {
            entry(out, "data/", "");
            entry(out, "data/one.txt", "one");
            entry(out, "data/two words.txt", "two");
            entry(out, "both.txt", "from the jar");
        }
        return jar;
    }

    static void connections(Path jar) throws Exception {
        URL url = URI.create("jar:" + jar.toUri() + "!/data/one.txt").toURL();
        System.out.println(text(url.openStream()));
        URLConnection opened = url.openConnection();
        System.out.println(opened instanceof JarURLConnection);
        JarURLConnection connection = (JarURLConnection) opened;
        System.out.println(shown(connection.getJarFileURL()) + " " + connection.getEntryName());
        System.out.println(connection.getContentLength() + " " + connection.getContentType() + " " + (connection.getLastModified() > 0));
        System.out.println(connection.getJarEntry() + " " + connection.getJarFile().size());
        System.out.println(connection.getAttributes().getValue("color"));
        System.out.println(connection.getMainAttributes().getValue("Implementation-Title"));
        System.out.println(connection.getManifest().getEntries().keySet());
        JarURLConnection alone = (JarURLConnection) url.openConnection();
        alone.setUseCaches(false);
        System.out.println(connection.getJarFile() == alone.getJarFile());
        alone.getJarFile().close();
        JarURLConnection whole = (JarURLConnection) new URL("jar:" + jar.toUri() + "!/").openConnection();
        System.out.println(whole.getEntryName() + " " + (whole.getJarFile() == connection.getJarFile()));
        URL spaced = new URL(url, "two%20words.txt");
        System.out.println(shown(spaced) + " " + text(spaced.openStream()));
        for (String missing : new String[] {"!/data/three.txt", "s!/data/one.txt"}) {
            try {
                new URL("jar:" + jar.toUri() + missing).openStream();
            } catch (FileNotFoundException | java.nio.file.NoSuchFileException e) {
                System.out.println(e.getClass().getName() + " " + shown(e.getMessage()));
            }
        }
    }

    static void loaders(Path directory, Path jar) throws Exception {
        Files.createDirectories(directory.resolve("open/data"));
        Files.writeString(directory.resolve("open/data/one.txt"), "open one");
        Files.writeString(directory.resolve("open/both.txt"), "from the directory");
        URL[] path = {jar.toUri().toURL(), directory.resolve("open").toUri().toURL()};
        try (URLClassLoader loader = new URLClassLoader("made", path, JarConnections.class.getClassLoader())) {
            System.out.println(shown(loader.getResource("both.txt")) + " " + shown(loader.findResource("none.txt")));
            for (URL url : Collections.list(loader.getResources("data/one.txt"))) {
                System.out.println(shown(url) + " " + text(url.openStream()));
            }
            System.out.println(text(loader.getResourceAsStream("data/two words.txt")));
            System.out.println(loader.getResourceAsStream("none.txt"));
            System.out.println(loader.getURLs().length + " " + loader.getName());
            System.out.println(loader.loadClass("JarConnections") == JarConnections.class);
            try {
                loader.loadClass("made.Missing");
            } catch (ClassNotFoundException e) {
                System.out.println(e.getMessage());
            }
        }
        URLClassLoader closed = new URLClassLoader(path, null);
        closed.close();
        System.out.println(closed.getResource("both.txt"));
    }

    public static void main(String[] args) throws Exception {
        Path directory = Files.createTempDirectory("jars");
        base = directory.toUri().toString();
        base = base.substring("file://".length(), base.length() - 1);
        Path jar = jar(directory);
        connections(jar);
        loaders(directory, jar);
    }
}
