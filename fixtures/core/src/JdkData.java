import java.net.IDN;
import java.text.Normalizer;
import java.time.Instant;
import java.time.ZoneId;
import java.util.Currency;
import java.util.Locale;
import java.util.TimeZone;

/** What reads a data file of the JDK. */
public class JdkData {
    public static void main(String[] args) {
        Currency dollar = Currency.getInstance(Locale.US);
        System.out.println(dollar + " " + dollar.getSymbol(Locale.US) + " " + dollar.getDefaultFractionDigits());
        System.out.println(Currency.getInstance("JPY").getNumericCode());
        System.out.println(Instant.EPOCH.atZone(ZoneId.of("Europe/Paris")));
        System.out.println(TimeZone.getTimeZone("America/Mexico_City").getOffset(0));
        System.out.println(IDN.toASCII("b\u00fccher.example"));
        System.out.println(Normalizer.normalize("e\u0301", Normalizer.Form.NFC).length());
        System.out.println(Character.getName('A'));
    }
}
