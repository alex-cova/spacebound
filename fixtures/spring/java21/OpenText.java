import java.net.*;
import java.nio.charset.StandardCharsets;
import java.text.*;
import java.util.*;

public class OpenText {
    static class Messages extends ListResourceBundle {
        protected Object[][] getContents() { return new Object[][] {{"greeting", "Hello, {0}"}, {"count", 3}}; }
    }

    public static void main(String[] args) throws Exception {
        System.out.println(URLEncoder.encode("a b&c=d/é ~*", StandardCharsets.UTF_8));
        System.out.println(HttpCookie.parse("Set-Cookie: id=42; Path=/shop; Max-Age=60; Secure; HttpOnly"));
        CookieManager cookies = new CookieManager();
        cookies.put(URI.create("http://example.com/shop/cart"), Map.of("Set-Cookie", List.of("k=v; Path=/shop")));
        System.out.println(cookies.get(URI.create("http://example.com/shop/pay"), Map.of()));
        ResourceBundle messages = new Messages();
        System.out.println(MessageFormat.format(messages.getString("greeting"), "you") + " " + messages.getObject("count") + " "
                + new TreeSet<>(messages.keySet()));
        try { messages.getString("none"); } catch (MissingResourceException e) { System.out.println(e.getMessage() + " " + e.getKey()); }
        ResourceBundle properties = new PropertyResourceBundle(new java.io.StringReader("a = 1\nb: two \\\n  lines\n"));
        System.out.println(properties.getString("a") + " " + properties.getString("b"));
        System.out.println(new Bidi("abc", Bidi.DIRECTION_LEFT_TO_RIGHT).isLeftToRight());
        System.out.println(Normalizer.normalize("é ﬁ", Normalizer.Form.NFD).length() + " " + Normalizer.normalize("é ﬁ", Normalizer.Form.NFKC));
    }
}
