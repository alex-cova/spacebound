import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.util.*;

public class FileUrls {
    public static void main(String[] a) throws Exception {
        Path d = Files.createTempDirectory("sburl");
        Path p = d.resolve("a b.txt");
        Files.writeString(p, "hello\nurl\n");
        p.toFile().setLastModified(1600000000000L);
        URL u = p.toUri().toURL();
        System.out.println(u.getProtocol() + " " + u.getPath().endsWith("/a%20b.txt"));
        try (InputStream in = u.openStream()) {
            System.out.println(new String(in.readAllBytes()).replace('\n', '|'));
        }
        URLConnection c = u.openConnection();
        c.setUseCaches(false);
        System.out.println(
                c.getContentLength()
                        + " "
                        + c.getContentLengthLong()
                        + " "
                        + c.getLastModified()
                        + " "
                        + c.getURL().equals(u)
                        + " "
                        + c.getUseCaches());
        try (BufferedReader r = new BufferedReader(new InputStreamReader(c.getInputStream()))) {
            System.out.println(r.readLine());
        }
        System.out.println(
                c.getContentType()
                        + " "
                        + c.getHeaderField("Last-Modified")
                        + " "
                        + c.getHeaderField("content-length")
                        + " "
                        + c.getHeaderFields().keySet());
        System.out.println(
                URLConnection.guessContentTypeFromName("x/A.HTML#y")
                        + " "
                        + URLConnection.guessContentTypeFromName("a.b/c")
                        + " "
                        + URLConnection.guessContentTypeFromName("p.jar?.x")
                        + " "
                        + URLConnection.guessContentTypeFromName("q.tar.gz"));
        StringBuilder all = new StringBuilder();
        for (String e :
                ".7z .a .css .js .json .xml .png .md .class .java .yaml .zip .svg .c .txt .exe .doc .docx .mjs .php .wasm .rs .kt .pdf .jpeg"
                        .split(" "))
            all.append(URLConnection.guessContentTypeFromName("f" + e)).append(",");
        System.out.println(all);
        try {
            new URL("file:/nope/x").openStream();
        } catch (FileNotFoundException e) {
            System.out.println(e.getMessage());
        }
        System.out.println(Paths.get(u.toURI()).equals(p) + " " + new File(u.toURI()).length());
        try {
            new URL(u, "b.txt").openConnection().getInputStream();
        } catch (FileNotFoundException e) {
            System.out.println("missing");
        }
        Files.delete(p);
        Files.delete(d);
    }
}
