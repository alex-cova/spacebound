import java.io.File;
import java.net.URI;
import java.net.URISyntaxException;
import java.util.HashMap;
import java.util.Map;

/** URIs, and the java.io.File methods that answer questions about a path. */
public class Locations {
    /** Prints beyond ASCII as escapes, whatever encoding the output has. */
    static void print(Object value) {
        StringBuilder out = new StringBuilder();
        for (char c : String.valueOf(value).toCharArray()) {
            if (c < 0x7f) {
                out.append(c);
            } else {
                out.append("<").append(Integer.toHexString(c)).append(">");
            }
        }
        System.out.println(out);
    }

    static void show(String text) {
        try {
            URI uri = new URI(text);
            print(uri + " scheme=" + uri.getScheme() + " ssp=" + uri.getSchemeSpecificPart()
                + " authority=" + uri.getAuthority() + " user=" + uri.getUserInfo() + " host=" + uri.getHost()
                + " port=" + uri.getPort() + " path=" + uri.getPath() + " raw=" + uri.getRawPath()
                + " query=" + uri.getQuery() + " fragment=" + uri.getFragment()
                + " absolute=" + uri.isAbsolute() + " opaque=" + uri.isOpaque() + " hash=" + uri.hashCode());
        } catch (URISyntaxException e) {
            print("rejected at " + e.getIndex() + ": " + e.getMessage());
        }
    }

    static void uris() throws URISyntaxException {
        show("http://user@example.org:8080/a/b%20c?q=1&r=%C3%A9#frag");
        show("classpath:org/example/beans.xml");
        show("jar:file:/lib/app.jar!/META-INF/spring.factories");
        show("file:/tmp/one%2Ftwo");
        show("file:///tmp/x");
        show("relative/path?x#y");
        show("mailto:someone@example.org");
        show("http://[::1]:80/");
        show("http://[fe80::1%25en0]/a%5B");
        show("http://10.0.0.1/");
        show("http://a_b/");
        show("http://300.1.1.1:99/x");
        show("");
        show("//host/only");
        // Escapes that are not UTF-8 decode to replacement characters.
        show("x:/%FF%C3%28%E2%82%F0%9F%98%80%ED%A0%80%C0%80%F0%9F");
        show("x:/\u00e9\u4e2d\ud83d\ude00");
        for (String bad : new String[] {
            "http://a b/", "http:", "1x:y", "x:/%zz", "x:/%4", "http://h:8x/", "http://[::1/", "a:/\u00a0b", "x:/{a}",
        }) {
            show(bad);
        }
        print(new URI("file", null, "/a b/50%/\u00e9\u00a0\u0085z#?", null));
        print(new URI("http", "me@you", "host", 81, "/p q", "a=b c&d=%", "f g").toString());
        print(new URI("mailto", "a b@c", null));
        URI base = URI.create("http://example.org/a/b/c?q");
        print(base.resolve("../d/./e") + " " + base.resolve("/x") + " " + base.resolve("?z")
            + " " + base.relativize(URI.create("http://example.org/a/b/c/d/e")));
        print(URI.create("http://h/a/./b/../../c//d").normalize());
        print(URI.create("http://h/\u00e9\u00fc x".replace(" ", "")).toASCIIString());
        print(URI.create("HTTP://Host/%c3").equals(URI.create("http://hOST/%C3")) + " "
            + URI.create("a:b").compareTo(URI.create("a:c")));
        Map<URI, String> map = new HashMap<>();
        map.put(URI.create("HTTP://H/"), "found");
        print(map.get(URI.create("http://h/")));
        try {
            URI.create("a b");
        } catch (IllegalArgumentException e) {
            print(e.getMessage() + " / " + e.getCause());
        }
        try {
            new URI("http", null, "relative", null);
        } catch (URISyntaxException e) {
            print(e.getMessage() + " input=" + e.getInput() + " reason=" + e.getReason());
        }
    }

    static void about(String label, File file) {
        print(label + " exists=" + file.exists() + " dir=" + file.isDirectory()
            + " file=" + file.isFile() + " read=" + file.canRead() + " write=" + file.canWrite()
            + " length=" + (file.isDirectory() ? -1 : file.length())
            + " modified=" + (file.lastModified() > 1600000000000L));
    }

    static void files() {
        print(File.separator + File.separatorChar + File.pathSeparator + File.pathSeparatorChar);
        for (String[] pair : new String[][] {
            {"/a/", "b"}, {"a", "/b//c/"}, {"", "x"}, {"/", "/y"}, {"a", ""}, {"/", ""}, {null, "z/"},
        }) {
            File file = new File(pair[0], pair[1]);
            File in = new File(pair[0] == null ? null : new File(pair[0]), pair[1]);
            print(file + " " + in + " " + file.isAbsolute() + " " + file.getParentFile());
        }
        print(new File("rel/x").getAbsoluteFile().equals(new File(new File("").getAbsoluteFile(), "rel/x")));

        File root = new File(System.getProperty("java.io.tmpdir"), "spacebound-locations-" + System.nanoTime());
        File nested = new File(root, "one two/th%ree");
        about("missing", root);
        print(nested.mkdir() + " " + nested.mkdirs() + " " + nested.mkdirs() + " " + root.mkdir());
        about("directory", nested);
        String prefix = root.toURI().toString();
        print(prefix.startsWith("file:/") + " " + prefix.endsWith("/"));
        print(nested.toURI().toString().substring(prefix.length()));
        print(new File(nested, "\u00e9#").toURI().toString().substring(prefix.length()));
        print(nested.toURI().getPath().equals(nested.getPath() + "/"));
        print(nested.delete() + " " + nested.getParentFile().delete() + " " + root.delete());
        about("deleted", root);
    }

    static void ranges() {
        print(Integer.parseInt("port:8080/", 5, 9, 10) + " " + Integer.parseInt("x-80000000", 1, 10, 16));
        String[] texts = {"12x4", "99999999999", "+", ""};
        for (String text : texts) {
            try {
                print(Integer.parseInt(text, 0, text.length(), 10));
            } catch (NumberFormatException e) {
                print(e.getMessage());
            }
        }
        try {
            Integer.parseInt("12", 1, 3, 10);
        } catch (IndexOutOfBoundsException e) {
            print("range " + e.getMessage());
        }
    }

    public static void main(String[] args) throws Exception {
        uris();
        files();
        ranges();
    }
}
