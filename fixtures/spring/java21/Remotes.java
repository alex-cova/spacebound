import java.lang.reflect.Proxy;
import java.net.ServerSocket;
import java.rmi.NoSuchObjectException;
import java.rmi.NotBoundException;
import java.rmi.Remote;
import java.rmi.RemoteException;
import java.rmi.registry.LocateRegistry;
import java.rmi.server.UnicastRemoteObject;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/** Calls objects through the JDK's RMI. */
public class Remotes {
    public interface Clock extends Remote {
        String at(int hour) throws RemoteException;
        List<String> list(Map<String, Integer> all) throws RemoteException;
        void fail(String text) throws RemoteException;
        Clock other() throws RemoteException;
    }

    static class Here implements Clock {
        final String name;
        Clock next;

        Here(String name) {
            this.name = name;
        }

        public String at(int hour) {
            return name + " " + hour + ":00";
        }

        public List<String> list(Map<String, Integer> all) {
            var out = new ArrayList<String>();
            new TreeMap<>(all).forEach((k, v) -> out.add(k + "=" + v));
            return out;
        }

        public void fail(String text) {
            throw new IllegalStateException(text);
        }

        public Clock other() {
            return next;
        }
    }

    public static void main(String[] args) throws Exception {
        System.setProperty("java.rmi.server.hostname", "127.0.0.1");
        int port;
        try (var free = new ServerSocket(0)) {
            port = free.getLocalPort();
        }
        var registry = LocateRegistry.createRegistry(port);
        var rome = new Here("Rome");
        var oslo = new Here("Oslo");
        rome.next = (Clock) UnicastRemoteObject.exportObject(oslo, 0);
        var stub = (Clock) UnicastRemoteObject.exportObject(rome, 0);
        registry.bind("rome", stub);
        var found = (Clock) LocateRegistry.getRegistry("127.0.0.1", port).lookup("rome");
        System.out.println(found.at(9) + " " + found.equals(stub) + " " + Proxy.isProxyClass(found.getClass()));
        System.out.println(found.list(Map.of("b", 2, "a", 1)));
        System.out.println(found.other().at(10));
        try {
            found.fail("no");
        } catch (IllegalStateException e) {
            System.out.println(e);
        }
        try {
            registry.lookup("nobody");
        } catch (NotBoundException e) {
            System.out.println(e);
        }
        System.out.println(Arrays.toString(registry.list()));
        System.out.println(UnicastRemoteObject.unexportObject(rome, true));
        try {
            found.at(1);
        } catch (NoSuchObjectException e) {
            System.out.println("NoSuchObjectException");
        }
        UnicastRemoteObject.unexportObject(oslo, true);
        UnicastRemoteObject.unexportObject(registry, true);
        System.out.println("end");
        System.exit(0);
    }
}
