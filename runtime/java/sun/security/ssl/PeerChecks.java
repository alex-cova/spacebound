package sun.security.ssl;

import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.List;
import javax.net.ssl.SNIHostName;
import javax.net.ssl.SNIServerName;

import sun.net.util.IPAddressUtil;
import sun.security.util.HostnameChecker;

/** What a client sends and checks of the name of its peer. The library of the system only checks the certificates. */
final class PeerChecks {
    private PeerChecks() {}

    /** The host, unless it is an address or has a single label, as in the JDK. */
    static String nameToSend(String host, List<SNIServerName> serverNames) {
        if (serverNames != null) {
            for (SNIServerName name : serverNames) {
                if (name instanceof SNIHostName) return ((SNIHostName) name).getAsciiName();
            }
            return null;
        }
        if (host == null || host.indexOf('.') <= 0 || host.endsWith(".") || IPAddressUtil.isIPv4LiteralAddress(host)
                || host.indexOf(':') >= 0) {
            return null;
        }
        return host;
    }

    /** `algorithm` is that of the parameters, or null. `sent` is the name that the client sent, or null. */
    static void checkName(String algorithm, String peerHost, String sent, X509Certificate certificate)
            throws CertificateException {
        if (algorithm == null || algorithm.isEmpty()) return;
        byte kind;
        if (algorithm.equalsIgnoreCase("HTTPS")) {
            kind = HostnameChecker.TYPE_TLS;
        } else if (algorithm.equalsIgnoreCase("LDAPS")) {
            kind = HostnameChecker.TYPE_LDAP;
        } else {
            throw new CertificateException("Unknown identification algorithm: " + algorithm);
        }
        String host = peerHost == null ? "" : peerHost;
        if (host.startsWith("[") && host.endsWith("]")) host = host.substring(1, host.length() - 1);
        if (sent != null && !sent.equalsIgnoreCase(host)) {
            try {
                HostnameChecker.getInstance(kind).match(sent, certificate);
                return;
            } catch (CertificateException e) {
                // The name of the peer may match.
            }
        }
        HostnameChecker.getInstance(kind).match(host, certificate);
    }
}
