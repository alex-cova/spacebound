import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.security.AlgorithmParameters;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.PublicKey;
import java.security.Signature;
import java.security.cert.CertificateFactory;
import java.security.interfaces.ECPrivateKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.security.spec.ECPrivateKeySpec;
import java.security.spec.MGF1ParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.PSSParameterSpec;
import java.security.spec.RSAPublicKeySpec;
import java.security.spec.X509EncodedKeySpec;
import java.util.Arrays;
import java.util.Collections;
import java.util.HexFormat;
import java.util.concurrent.Callable;
import javax.crypto.Cipher;
import javax.crypto.KEM;
import javax.crypto.KeyAgreement;
import javax.crypto.spec.SecretKeySpec;

/** Pairs of keys: signatures, a key that two parties agree on, their formats and stores. The keys differ in each run. */
public class PublicKeys {
    static void show(String name, Callable<?> task) {
        try {
            System.out.println(name + ": " + task.call());
        } catch (Exception e) {
            System.out.println(name + ": " + e + (e.getCause() == null ? "" : " because of " + e.getCause()));
        }
    }

    static KeyPair pair(String algorithm, Object size) throws Exception {
        KeyPairGenerator keys = KeyPairGenerator.getInstance(algorithm);
        if (size instanceof Integer bits) {
            keys.initialize(bits);
        } else if (size instanceof String curve) {
            keys.initialize(new ECGenParameterSpec(curve));
        }
        return keys.generateKeyPair();
    }

    /** Whether the signature fits the text, and another text. */
    static String signs(String algorithm, KeyPair keys, PSSParameterSpec parameters) throws Exception {
        Signature signature = Signature.getInstance(algorithm);
        if (parameters != null) signature.setParameter(parameters);
        signature.initSign(keys.getPrivate());
        signature.update(new byte[] {1, 2, 3});
        byte[] signed = signature.sign();
        signature.initVerify(keys.getPublic());
        signature.update(new byte[] {1, 2, 3});
        boolean same = signature.verify(signed);
        signature.update(new byte[] {1, 2, 4});
        return same + " " + signature.verify(signed);
    }

    static String agree(String algorithm, KeyPair one, KeyPair other) throws Exception {
        KeyAgreement agreement = KeyAgreement.getInstance(algorithm);
        agreement.init(one.getPrivate());
        agreement.doPhase(other.getPublic(), true);
        byte[] secret = agreement.generateSecret();
        agreement.init(other.getPrivate());
        agreement.doPhase(one.getPublic(), true);
        return Arrays.equals(secret, agreement.generateSecret()) + " " + secret.length;
    }

    public static void main(String[] args) {
        show("RSA", () -> signs("SHA256withRSA", pair("RSA", 1024), null));
        show("RSASSA-PSS", () -> signs("RSASSA-PSS", pair("RSA", 1024), new PSSParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA256, 32, 1)));
        show("DSA", () -> signs("SHA256withDSA", pair("DSA", 1024), null));
        show("Ed25519", () -> signs("Ed25519", pair("Ed25519", null), null));
        for (String curve : new String[] {"secp256r1", "secp384r1", "secp521r1"}) {
            show(curve, () -> signs("SHA256withECDSA", pair("EC", curve), null) + ", " + agree("ECDH", pair("EC", curve), pair("EC", curve)));
        }
        show("X25519", () -> agree("XDH", pair("X25519", null), pair("X25519", null)));
        show("DH", () -> agree("DH", pair("DH", 2048), pair("DH", 2048)));
        show("KEM", () -> {
            KeyPair keys = pair("X25519", null);
            KEM.Encapsulated sent = KEM.getInstance("DHKEM").newEncapsulator(keys.getPublic()).encapsulate();
            return KEM.getInstance("DHKEM").newDecapsulator(keys.getPrivate()).decapsulate(sent.encapsulation()).equals(sent.key());
        });
        show("OAEP", () -> {
            KeyPair keys = pair("RSA", 1024);
            Cipher cipher = Cipher.getInstance("RSA/ECB/OAEPWithSHA-256AndMGF1Padding");
            cipher.init(Cipher.ENCRYPT_MODE, keys.getPublic());
            byte[] encrypted = cipher.doFinal("secret".getBytes());
            cipher.init(Cipher.DECRYPT_MODE, keys.getPrivate());
            return new String(cipher.doFinal(encrypted)) + " " + encrypted.length;
        });

        show("numbers of a key", () -> {
            AlgorithmParameters parameters = AlgorithmParameters.getInstance("EC");
            parameters.init(new ECGenParameterSpec("secp256r1"));
            ECParameterSpec curve = parameters.getParameterSpec(ECParameterSpec.class);
            KeyFactory keys = KeyFactory.getInstance("EC");
            ECPrivateKey key = (ECPrivateKey) keys.generatePrivate(new ECPrivateKeySpec(BigInteger.valueOf(12345678901L), curve));
            byte[] encoded = key.getEncoded();
            return HexFormat.of().formatHex(encoded) + " " + keys.generatePrivate(new PKCS8EncodedKeySpec(encoded)).equals(key) + " " + curve;
        });
        show("RSA key", () -> {
            KeyFactory keys = KeyFactory.getInstance("RSA");
            PublicKey key = keys.generatePublic(new RSAPublicKeySpec(BigInteger.TWO.pow(1023).add(BigInteger.ONE), BigInteger.valueOf(65537)));
            return keys.getKeySpec(key, RSAPublicKeySpec.class).getPublicExponent() + " " + key;
        });
        show("no key", () -> KeyFactory.getInstance("RSA").generatePublic(new X509EncodedKeySpec(new byte[] {1, 2})));
        show("no certificate", () -> CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream("no".getBytes())));

        show("key store", () -> {
            char[] password = "password".toCharArray();
            KeyStore store = KeyStore.getInstance("PKCS12");
            store.load(null, password);
            store.setEntry("entry", new KeyStore.SecretKeyEntry(new SecretKeySpec(new byte[16], "AES")), new KeyStore.PasswordProtection(password));
            ByteArrayOutputStream file = new ByteArrayOutputStream();
            store.store(file, password);
            KeyStore read = KeyStore.getInstance(KeyStore.getDefaultType());
            read.load(new ByteArrayInputStream(file.toByteArray()), password);
            return Collections.list(read.aliases()) + " " + read.getKey("entry", password).getEncoded().length;
        });
    }
}
