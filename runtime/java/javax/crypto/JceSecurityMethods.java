package javax.crypto;

import java.net.URL;
import java.security.CodeSource;
import java.security.ProtectionDomain;
import java.security.Provider;
import java.security.Security;

/** Methods that replace those of <code>JceSecurity</code>. See the README of these sources. */
final class JceSecurityMethods {
    /** Takes the place of the private field. */
    static final CryptoPermissions defaultPolicy = new CryptoPermissions();

    /**
     * The JDK's method reads the files of the policy in the directory of the JDK. They allow all keys, unless the
     * property <code>crypto.policy</code> names another directory, which a program does not have.
     */
    static void setupJurisdictionPolicies() {
        String policy = Security.getProperty("crypto.policy");
        if (policy != null && !policy.equals("unlimited")) {
            throw new SecurityException("Can't read cryptographic policy directory: " + policy);
        }
        defaultPolicy.add(CryptoAllPermission.INSTANCE);
    }

    /** OpenJDK trusts every provider: its check returns before it opens the file of the provider. */
    static Exception getVerificationResult(Provider provider) {
        return null;
    }

    /** Where the class comes from, or null. The JDK's method keeps the answers. */
    static URL getCodeBase(Class<?> type) {
        ProtectionDomain domain = type.getProtectionDomain();
        CodeSource source = domain == null ? null : domain.getCodeSource();
        return source == null ? null : source.getLocation();
    }
}
