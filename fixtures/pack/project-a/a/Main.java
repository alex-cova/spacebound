package a;

import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import shared.Pricing;

public class Main {
    public static void main(String[] args) throws Exception {
        int total = Pricing.total(7, 3);
        String resource;
        try (InputStream in = Pricing.class.getResourceAsStream("pricing.txt")) {
            resource = in == null ? "missing" : new String(in.readAllBytes(), StandardCharsets.UTF_8).trim();
        }
        System.out.println(Pricing.label("tea") + " " + total + " " + resource);
    }
}
