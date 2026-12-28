import java.net.NetPermission;
import java.net.SocketPermission;

public class NetworkPermissions {
    public static void main(String[] args) {
        var hosts = new SocketPermission("*.example.org:80-90", "connect,resolve");
        System.out.println(hosts);
        System.out.println(hosts.implies(new SocketPermission("a.example.org:85", "connect")));
        System.out.println(hosts.implies(new SocketPermission("example.com:85", "connect")));
        System.out.println(new NetPermission("getCookieHandler"));
        System.out.println(new SocketPermission("*", "accept,resolve").getActions());
        System.out.println(new SocketPermission("[::1]:1-", "listen"));
    }
}
