import java.net.IDN;
import java.net.URI;
import java.text.Normalizer;

/** Unicode's normal forms, and what uses them. */
public class NormalForms {
    static String hex(String s) {
        StringBuilder out = new StringBuilder();
        s.codePoints().forEach(c -> out.append(Integer.toHexString(c)).append(' '));
        return out.toString().trim();
    }

    public static void main(String[] args) throws Exception {
        for (String text : new String[] {"caf\u00e9", "e\u0301", "\u1e9b\u0323", "\uac00\ub098", "\ufb01", "\u2460", "plain"}) {
            for (Normalizer.Form form : Normalizer.Form.values()) {
                System.out.println(form + " " + hex(text) + " -> " + hex(Normalizer.normalize(text, form)) + " "
                    + Normalizer.isNormalized(text, form));
            }
        }
        System.out.println(IDN.toASCII("b\u00fccher.example") + " " + hex(IDN.toUnicode("xn--bcher-kva.example")));
        System.out.println(new URI("http://a/e\u0301\u4e2d").toASCIIString());
    }
}
