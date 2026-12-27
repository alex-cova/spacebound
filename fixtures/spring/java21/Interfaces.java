import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.InterfaceAddress;
import java.net.NetworkInterface;
import java.util.Collections;
import java.util.HexFormat;

/** The network interfaces of the machine. */
public class Interfaces {
    static void show(NetworkInterface each, String indent) throws Exception {
        byte[] hardware = each.getHardwareAddress();
        // The exact bytes are virtualized differently by macOS privacy and
        // the JVM's own resolver; compare presence and length, not the host MAC.
        System.out.println(indent + each + " " + each.getDisplayName() + " " + each.getIndex() + " " + each.isUp() + " "
                + each.isLoopback() + " " + each.isPointToPoint() + " " + each.supportsMulticast() + " " + each.getMTU() + " "
                + (hardware == null ? "none" : "hw:" + hardware.length) + " " + each.isVirtual());
        for (InterfaceAddress address : each.getInterfaceAddresses()) {
            System.out.println(indent + "  " + address);
        }
        for (InetAddress address : Collections.list(each.getInetAddresses())) {
            System.out.println(indent + "  " + address + " " + address.isLinkLocalAddress()
                    + (address instanceof Inet6Address six ? " " + six.getScopeId() : ""));
            System.out.println(indent + "  " + each.equals(NetworkInterface.getByInetAddress(address)));
        }
        for (NetworkInterface child : Collections.list(each.getSubInterfaces())) {
            show(child, indent + "  ");
        }
    }

    public static void main(String[] args) throws Exception {
        for (NetworkInterface each : Collections.list(NetworkInterface.getNetworkInterfaces())) {
            show(each, "");
            System.out.println(each.equals(NetworkInterface.getByName(each.getName())) + " "
                    + each.equals(NetworkInterface.getByIndex(each.getIndex())));
        }
        System.out.println(NetworkInterface.getByName("nothing") + " " + NetworkInterface.getByIndex(99999));
        System.out.println(NetworkInterface.getByInetAddress(InetAddress.getLoopbackAddress()).isLoopback());
    }
}
