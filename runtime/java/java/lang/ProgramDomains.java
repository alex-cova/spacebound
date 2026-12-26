package java.lang;

import java.net.MalformedURLException;
import java.net.URL;
import java.nio.file.Path;
import java.security.AllPermission;
import java.security.CodeSource;
import java.security.Permissions;
import java.security.ProtectionDomain;
import java.security.cert.Certificate;

/** Where the classes of a native program come from: its executable, and for those of the JDK, nowhere. */
final class ProgramDomains {
    static final class OfJDK {
        static final ProtectionDomain DOMAIN = new ProtectionDomain(null, everything());
    }

    static final class OfProgram {
        static final ProtectionDomain DOMAIN = new ProtectionDomain(
                new CodeSource(location(), (Certificate[]) null), new Permissions(), ClassLoader.getSystemClassLoader(), null);

        @SuppressWarnings("deprecation")
        private static URL location() {
            try {
                return Path.of(executable()).toUri().toURL();
            } catch (MalformedURLException e) {
                throw new InternalError(e);
            }
        }
    }

    private static Permissions everything() {
        Permissions all = new Permissions();
        all.add(new AllPermission());
        return all;
    }

    private static native String executable();
}
