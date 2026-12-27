package jdk.internal.util;

import java.util.HashMap;

/** Past the VM's native property table, the properties are the runtime's. */
public class SystemProps$Raw {
    private static final int FIXED_LENGTH = 39;
    private final String[] platformProps;

    SystemProps$Raw() {
        platformProps = platformProperties();
    }

    String propDefault(int index) {
        return platformProps[index];
    }

    private HashMap<String, String> cmdProperties() {
        return new HashMap<>();
    }

    private static String[] vmProperties() {
        return new String[0];
    }

    private static String[] platformProperties() {
        String[] props = new String[FIXED_LENGTH];
        props[0] = System.getProperty("user.country");
        props[1] = System.getProperty("user.language");
        props[2] = System.getProperty("user.script");
        props[3] = System.getProperty("user.variant");
        props[4] = System.getProperty("file.encoding");
        props[5] = System.getProperty("file.separator");
        props[6] = System.getProperty("format.country");
        props[7] = System.getProperty("format.language");
        props[8] = System.getProperty("format.script");
        props[9] = System.getProperty("format.variant");
        props[10] = System.getProperty("ftp.nonProxyHosts");
        props[11] = System.getProperty("ftp.proxyHost");
        props[12] = System.getProperty("ftp.proxyPort");
        props[13] = System.getProperty("http.nonProxyHosts");
        props[14] = System.getProperty("http.proxyHost");
        props[15] = System.getProperty("http.proxyPort");
        props[16] = System.getProperty("https.proxyHost");
        props[17] = System.getProperty("https.proxyPort");
        props[18] = System.getProperty("java.io.tmpdir");
        props[19] = System.lineSeparator();
        props[20] = System.getProperty("os.arch");
        props[21] = System.getProperty("os.name");
        props[22] = System.getProperty("os.version");
        props[23] = System.getProperty("path.separator");
        props[24] = System.getProperty("socksNonProxyHosts");
        props[25] = System.getProperty("socksProxyHost");
        props[26] = System.getProperty("socksProxyPort");
        props[27] = System.getProperty("stderr.encoding");
        props[28] = System.getProperty("stdout.encoding");
        props[29] = System.getProperty("sun.arch.abi");
        props[30] = System.getProperty("sun.arch.data.model");
        props[31] = System.getProperty("sun.cpu.endian");
        props[32] = System.getProperty("sun.cpu.isalist");
        props[33] = System.getProperty("sun.io.unicode.encoding");
        props[34] = System.getProperty("sun.jnu.encoding");
        props[35] = System.getProperty("sun.os.patch.level");
        props[36] = System.getProperty("user.dir");
        props[37] = System.getProperty("user.home");
        props[38] = System.getProperty("user.name");
        return props;
    }
}
