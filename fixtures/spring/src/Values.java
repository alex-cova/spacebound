import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.Currency;
import java.util.Locale;
import java.util.UUID;
import java.util.zip.CRC32;

/** Currencies, UUIDs, Base64 and checksums. */
public class Values {
    public static void main(String[] args) {
        for (String code : new String[] {"USD", "EUR", "JPY", "MXN", "XAU"}) {
            Currency currency = Currency.getInstance(code);
            System.out.println(
                    currency
                            + " "
                            + currency.getDefaultFractionDigits()
                            + " "
                            + currency.getNumericCode()
                            + " "
                            + currency.getNumericCodeAsString()
                            + " "
                            + (currency == Currency.getInstance(code)));
        }
        System.out.println(
                Currency.getInstance(Locale.US)
                        + " "
                        + Currency.getInstance(Locale.FRANCE)
                        + " "
                        + Currency.getInstance(Locale.JAPAN)
                        + " "
                        + Currency.getAvailableCurrencies().size());
        try {
            Currency.getInstance("ABC");
        } catch (IllegalArgumentException e) {
            System.out.println(e);
        }

        UUID id = UUID.fromString("123e4567-e89b-12d3-a456-426614174000");
        System.out.println(
                id
                        + " "
                        + id.version()
                        + " "
                        + id.variant()
                        + " "
                        + id.hashCode()
                        + " "
                        + id.getMostSignificantBits()
                        + " "
                        + id.timestamp());
        System.out.println(
                id.equals(UUID.fromString(id.toString()))
                        + " "
                        + id.compareTo(new UUID(1, 2))
                        + " "
                        + new UUID(1, 2)
                        + " "
                        + UUID.fromString("1-2-3-4-5"));
        UUID named =
                UUID.nameUUIDFromBytes(
                        "A name that is longer than one block of sixty-four bytes, so two."
                                .getBytes());
        System.out.println(
                named + " " + named.version() + " " + UUID.nameUUIDFromBytes(new byte[0]));
        UUID random = UUID.randomUUID();
        System.out.println(
                random.version() + " " + random.variant() + " " + random.equals(UUID.randomUUID()));
        for (String bad : new String[] {"", "123e4567", "123e4567-e89b-12d3-a456-42661417400g"}) {
            try {
                UUID.fromString(bad);
            } catch (IllegalArgumentException e) {
                System.out.println(e);
            }
        }

        byte[] text = "user:pässword ~~~???".getBytes(StandardCharsets.UTF_8);
        String encoded = Base64.getEncoder().encodeToString(text);
        System.out.println(
                encoded + " " + Base64.getUrlEncoder().withoutPadding().encodeToString(text));
        System.out.println(new String(Base64.getDecoder().decode(encoded), StandardCharsets.UTF_8));
        System.out.print(
                new String(
                        Base64.getMimeEncoder().encode(new byte[80]), StandardCharsets.ISO_8859_1));
        System.out.println(" " + Base64.getMimeDecoder().decode("QUJD\r\nREVG").length);
        try {
            Base64.getDecoder().decode("a*b=");
        } catch (IllegalArgumentException e) {
            System.out.println(e);
        }

        var checksum = new CRC32();
        checksum.update(text);
        checksum.update(7);
        System.out.println(checksum.getValue());
    }
}
