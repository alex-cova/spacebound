import java.net.IDN;

/** Names of hosts, plain and encoded. */
public class HostNames {
    static void show(String name) {
        StringBuilder text = new StringBuilder();
        for (char c : IDN.toUnicode(name).toCharArray()) {
            text.append(c < 0x7F ? String.valueOf(c) : String.format("<%04x>", (int) c));
        }
        System.out.println(name + " " + text);
    }

    static void encode(String name, int flags) {
        try {
            System.out.println(IDN.toASCII(name, flags));
        } catch (IllegalArgumentException e) {
            System.out.println(e);
        }
    }

    public static void main(String[] args) {
        for (String name : new String[] {
            "example.com", "Example.COM.", ".", "xn--mnchen-3ya.de", "www.xn--fiqs8s", "xn--bcher-kva.xn--p1ai",
            "xn--mgbh0fb.xn--kgbechtv", "XN--BCHER-KVA.ch", "xn--n3h.net", "xn--", "xn--a", "xn--99999999", "a.b.c",
        }) show(name);
        encode("example.com", 0);
        encode("a_b.example", 0);
        encode("a_b.example", IDN.USE_STD3_ASCII_RULES);
        encode("-a.example", IDN.USE_STD3_ASCII_RULES);
        encode("a..b", 0);
        encode("a".repeat(63) + ".b", 0);
        encode("a".repeat(64) + ".b", 0);
        encode("xn--mnchen-3ya.de", IDN.USE_STD3_ASCII_RULES);
    }
}
