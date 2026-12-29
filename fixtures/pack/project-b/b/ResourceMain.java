package b;

import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import shared.Pricing;

public class ResourceMain {
    public static void main(String[] args) throws Exception {
        String resource;
        try (InputStream in = Pricing.class.getResourceAsStream("pricing.txt")) {
            resource = in == null ? "missing" : new String(in.readAllBytes(), StandardCharsets.UTF_8).trim();
        }
        System.out.println(Pricing.label("bread") + " " + Pricing.total(2, 5) + " " + resource);
    }
}
