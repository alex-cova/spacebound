import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.URL;
import java.net.UnknownHostException;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Addresses, and URLs that name hosts. */
public class Addresses {
    public static void main(String[] args) throws Exception {
        URL page = new URL("http://localhost:8080/a/b?x=1#f");
        System.out.println(page + " " + page.getHost() + " " + page.getPort() + " " + page.getDefaultPort());
        System.out.println(page.getFile() + " " + page.getRef() + " " + page.toURI().equals(URI.create(page.toString())));
        URL secure = URI.create("https://example.com/x").toURL();
        System.out.println(secure + " " + secure.getDefaultPort() + " " + new URL(secure, "../y?z"));
        // Two names of one host.
        URL same = new URL("http://127.0.0.1:8080/a/b?x=1#f");
        System.out.println(page.equals(same) + " " + page.sameFile(same) + " " + (page.hashCode() == same.hashCode()));
        Set<URL> pages = new HashSet<>(List.of(page, secure));
        System.out.println(pages.contains(same) + " " + pages.contains(new URL("http://127.0.0.1/a/b?x=1#f")));

        System.out.println(InetAddress.getByName("127.0.0.1") + " " + InetAddress.getLoopbackAddress());
        System.out.println(InetAddress.getByName("localhost").isLoopbackAddress());
        InetAddress ten = InetAddress.getByAddress(new byte[] {10, 1, 2, 3});
        System.out.println(ten + " " + ten.isSiteLocalAddress() + " " + ten.equals(InetAddress.getByName("10.1.2.3")));
        InetAddress six = InetAddress.getByName("::1");
        System.out.println(six + " " + six.isLoopbackAddress() + " " + InetAddress.getByName("[2001:db8::7]"));
        System.out.println(InetAddress.getByName("::ffff:1.2.3.4"));
        System.out.println(InetAddress.getByAddress(new byte[] {127, 0, 0, 1}).getHostName());
        for (String name : List.of("nope.invalid", "1.2.3.4.5", "[::1", "::g")) {
            try {
                System.out.println(InetAddress.getByName(name));
            } catch (UnknownHostException e) {
                System.out.println(e);
            }
        }

        InetSocketAddress end = new InetSocketAddress("localhost", 80);
        System.out.println(end + " " + end.getHostString() + " " + end.getPort() + " " + end.isUnresolved());
        System.out.println(InetSocketAddress.createUnresolved("h", 1) + " " + new InetSocketAddress(7).getPort());
        try {
            new InetSocketAddress(70000);
        } catch (IllegalArgumentException e) {
            System.out.println(e);
        }
    }
}
