package java.net;

import java.util.ArrayList;
import java.util.List;
import jdk.internal.misc.Unsafe;

/** The native methods of <code>NetworkInterface</code>. See the README of these sources. */
final class NetworkInterfaceMethods {
    private static final Unsafe UNSAFE = Unsafe.getUnsafe();

    /**
     * A line for each address: the name of the interface, its number and
     * whether it has broadcasts, the address in hexadecimal digits, the
     * length of the network's part and, for IPv4, the broadcast address.
     */
    private static native String describe() throws SocketException;

    /** An interface while its addresses are collected. The JDK lists the last ones first. */
    private static final class Found {
        final NetworkInterface made = new NetworkInterface();
        final List<InetAddress> addresses = new ArrayList<>();
        final List<InterfaceAddress> bindings = new ArrayList<>();
        final List<Found> children = new ArrayList<>();
        final String name;

        Found(String name, int index, Found parent) {
            this.name = name;
            UNSAFE.putReference(made, UNSAFE.objectFieldOffset(NetworkInterface.class, "name"), name);
            UNSAFE.putReference(made, UNSAFE.objectFieldOffset(NetworkInterface.class, "displayName"), name);
            UNSAFE.putInt(made, UNSAFE.objectFieldOffset(NetworkInterface.class, "index"), index);
            if (parent != null) {
                UNSAFE.putReference(made, UNSAFE.objectFieldOffset(NetworkInterface.class, "parent"), parent.made);
                UNSAFE.putBoolean(made, UNSAFE.objectFieldOffset(NetworkInterface.class, "virtual"), true);
            }
        }

        static Found of(List<Found> known, String name, int index, Found parent) {
            for (Found each : known) {
                if (each.name.equals(name)) {
                    return each;
                }
            }
            Found added = new Found(name, index, parent);
            known.add(0, added);
            return added;
        }

        void add(InetAddress address, int length, InetAddress broadcast) {
            addresses.add(0, address);
            InterfaceAddress binding = new InterfaceAddress();
            UNSAFE.putReference(binding, UNSAFE.objectFieldOffset(InterfaceAddress.class, "address"), address);
            UNSAFE.putReference(binding, UNSAFE.objectFieldOffset(InterfaceAddress.class, "broadcast"), broadcast);
            UNSAFE.putShort(binding, UNSAFE.objectFieldOffset(InterfaceAddress.class, "maskLength"), (short) length);
            bindings.add(0, binding);
        }

        NetworkInterface finish() {
            UNSAFE.putReference(
                    made, UNSAFE.objectFieldOffset(NetworkInterface.class, "addrs"), addresses.toArray(new InetAddress[0]));
            UNSAFE.putReference(
                    made, UNSAFE.objectFieldOffset(NetworkInterface.class, "bindings"),
                    bindings.toArray(new InterfaceAddress[0]));
            NetworkInterface[] childs = new NetworkInterface[children.size()];
            for (int i = 0; i < childs.length; i++) {
                childs[i] = children.get(i).finish();
            }
            UNSAFE.putReference(made, UNSAFE.objectFieldOffset(NetworkInterface.class, "childs"), childs);
            return made;
        }
    }

    private static byte[] bytes(String digits) {
        byte[] bytes = new byte[digits.length() / 2];
        for (int i = 0; i < bytes.length; i++) {
            bytes[i] = (byte) Integer.parseInt(digits, 2 * i, 2 * i + 2, 16);
        }
        return bytes;
    }

    /** An IPv6 address names its interface. */
    private static InetAddress address(byte[] bytes, int index, NetworkInterface owner) throws UnknownHostException {
        if (bytes.length == 4) {
            return InetAddress.getByAddress(bytes);
        }
        // The constructor looks for the number in the addresses of the interface.
        long addresses = UNSAFE.objectFieldOffset(NetworkInterface.class, "addrs");
        UNSAFE.putReference(owner, addresses, new InetAddress[] {Inet6Address.getByAddress(null, bytes, index)});
        return Inet6Address.getByAddress(null, bytes, owner);
    }

    private static List<Found> find() throws SocketException {
        List<Found> all = new ArrayList<>();
        for (String line : describe().split("\n")) {
            if (line.isEmpty()) {
                continue;
            }
            String[] parts = line.split(" ", -1);
            int index = Integer.parseInt(parts[1]);
            int length = Integer.parseInt(parts[3]);
            int colon = parts[0].indexOf(':');
            Found owner = Found.of(all, colon < 0 ? parts[0] : parts[0].substring(0, colon), index, null);
            try {
                InetAddress address = address(bytes(parts[2]), index, owner.made);
                InetAddress broadcast = parts[4].isEmpty() ? null : InetAddress.getByAddress(bytes(parts[4]));
                owner.add(address, length, broadcast);
                if (colon >= 0) {
                    Found.of(owner.children, parts[0], index, owner).add(address, length, broadcast);
                }
            } catch (UnknownHostException e) {
                throw new SocketException(e.getMessage(), e);
            }
        }
        return all;
    }

    static NetworkInterface[] getAll() throws SocketException {
        List<Found> found = find();
        NetworkInterface[] all = new NetworkInterface[found.size()];
        for (int i = 0; i < all.length; i++) {
            all[i] = found.get(i).finish();
        }
        return all;
    }

    static NetworkInterface getByName0(String name) throws SocketException {
        int colon = name.indexOf(':');
        for (Found each : find()) {
            if (colon < 0 ? each.name.equals(name) : name.startsWith(each.name + ":")) {
                NetworkInterface made = each.finish();
                if (colon < 0) {
                    return made;
                }
                for (Found child : each.children) {
                    if (child.name.equals(name)) {
                        return child.made;
                    }
                }
            }
        }
        return null;
    }

    static NetworkInterface getByIndex0(int index) throws SocketException {
        for (Found each : find()) {
            if (each.made.getIndex() == index) {
                return each.finish();
            }
        }
        return null;
    }

    static NetworkInterface getByInetAddress0(InetAddress address) throws SocketException {
        int scope = -1;
        if (address instanceof Inet6Address) {
            int id = ((Inet6Address) address).getScopeId();
            if (id > 0) {
                scope = id;
            }
        }
        for (Found each : find()) {
            // Two interfaces can share a link-local address (awdl0 and llw0
            // on macOS). The scope id selects the interface the address
            // belongs to; without it Inet6Address.equals cannot tell them
            // apart.
            if (scope > 0 && each.made.getIndex() != scope) {
                continue;
            }
            if (each.addresses.contains(address)) {
                return each.finish();
            }
        }
        return null;
    }
}
