import java.io.File;
import java.net.MalformedURLException;
import java.net.URI;
import java.net.URL;
import java.util.HashSet;
import java.util.Set;

/** Parsing, resolving and comparing file and jar URLs. Nothing here opens one. */
public class Urls {
    static void show(URL url) {
        System.out.println(url + " protocol=" + url.getProtocol() + " authority=" + url.getAuthority()
            + " host=" + url.getHost() + " port=" + url.getPort() + "/" + url.getDefaultPort()
            + " file=" + url.getFile() + " path=" + url.getPath() + " query=" + url.getQuery()
            + " ref=" + url.getRef() + " user=" + url.getUserInfo() + " same=" + url.toExternalForm().equals(url.toString()));
    }

    static void parse(String spec) {
        try {
            show(new URL(spec));
        } catch (MalformedURLException e) {
            System.out.println("rejected: " + e.getMessage());
        }
    }

    public static void main(String[] args) throws Exception {
        for (String spec : new String[] {
            "file:/tmp/a%20b/c.xml", "file:///tmp/x?q=1#part", "file:relative/../y", "FILE:/Upper",
            "jar:file:/lib/app.jar!/META-INF/spring.factories", "jar:file:/lib/app.jar!/",
            "jar:file:/lib/app.jar", "classpath:beans.xml", "no-protocol", "", "nope:/x", ":/x", "url:file:/tmp/u",
        }) {
            parse(spec);
        }
        URL base = new URL("file:/a/b/c/d.xml?x#y");
        show(new URL(base, "../e.xml"));
        show(new URL(base, "/f/./g/../h"));
        show(new URL(base, "#other"));
        show(new URL(base, "file:/z"));
        URL jar = new URL("jar:file:/lib/app.jar!/org/example/One.class");
        show(new URL(jar, "Two.class"));
        show(new URL(jar, "/top.txt"));
        show(new URL("file", "", "/three args"));
        try {
            new URL(jar, "file.txt!/x");
        } catch (MalformedURLException e) {
            System.out.println("rejected: " + e.getMessage());
        }

        System.out.println(base.equals(new URL("file:/a/b/c/d.xml?x#y")) + " " + base.equals(new URL("file:/a/b/c/d.xml?x"))
            + " " + base.sameFile(new URL("file:/a/b/c/d.xml?x")) + " " + base.equals("file:/a/b/c/d.xml?x#y")
            + " " + (base.hashCode() == new URL("file:/a/b/c/d.xml?x#y").hashCode()));
        System.out.println(jar.equals(new URL("jar:file:/lib/app.jar!/org/example/One.class")) + " " + jar.sameFile(base));
        Set<URL> set = new HashSet<>();
        set.add(base);
        set.add(new URL("file:/a/b/c/d.xml?x#y"));
        set.add(jar);
        System.out.println(set.size() + " " + set.contains(jar));

        System.out.println(base.toURI() + " " + new URL("file:/a%20b").toURI().getPath());
        try {
            new URL("file:/a b").toURI();
        } catch (java.net.URISyntaxException e) {
            System.out.println(e.getMessage());
        }
        show(new File("/tmp/some dir/x.txt").toURI().toURL());
        show(URI.create("jar:file:/a.jar!/b").toURL());
        try {
            URI.create("relative").toURL();
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        try {
            new URL("foo:/x");
        } catch (MalformedURLException e) {
            System.out.println(e + " / " + e.getCause());
        }
    }
}
