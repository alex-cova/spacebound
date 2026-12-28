import java.net.InetAddress;
import java.net.UnknownHostException;
import java.net.spi.InetAddressResolver;
import java.net.spi.InetAddressResolverProvider;
import java.util.stream.Stream;

/** A program-supplied host resolver, found through META-INF/services. */
public class Resolvers {
    public static class Provider extends InetAddressResolverProvider {
        public String name() {
            return "test-resolver";
        }

        public InetAddressResolver get(Configuration config) {
            return new InetAddressResolver() {
                public Stream<InetAddress> lookupByName(String host, LookupPolicy policy)
                        throws UnknownHostException {
                    if (host.equals("probe.invalid")) {
                        return Stream.of(InetAddress.getByAddress(host, new byte[] {10, 9, 8, 7}));
                    }
                    return config.builtinResolver().lookupByName(host, policy);
                }

                public String lookupByAddress(byte[] addr) throws UnknownHostException {
                    if (addr.length == 4 && addr[0] == 10 && addr[1] == 9 && addr[2] == 8 && addr[3] == 7) {
                        return "reverse.invalid";
                    }
                    return config.builtinResolver().lookupByAddress(addr);
                }
            };
        }
    }

    public static void main(String[] args) throws Exception {
        InetAddress probe = InetAddress.getByName("probe.invalid");
        System.out.println("forward=" + probe.getHostName() + " " + probe.getHostAddress());
        InetAddress reverse = InetAddress.getByAddress(new byte[] {10, 9, 8, 7});
        System.out.println("reverse=" + reverse.getHostName());
        InetAddress local = InetAddress.getByName("localhost");
        System.out.println("builtin=" + local.isLoopbackAddress());
    }
}
