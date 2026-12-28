import com.sun.net.httpserver.HttpServer;
import java.net.Authenticator;
import java.net.HttpURLConnection;
import java.net.InetSocketAddress;
import java.net.PasswordAuthentication;
import java.net.URI;
import java.security.MessageDigest;
import java.time.LocalDate;
import java.time.chrono.HijrahDate;
import java.time.chrono.JapaneseDate;
import java.time.chrono.MinguoDate;
import java.time.chrono.ThaiBuddhistDate;
import java.util.Calendar;
import java.util.HexFormat;
import java.util.Locale;
import java.util.TimeZone;
import java.util.random.RandomGenerator;
import java.util.random.RandomGenerator.SplittableGenerator;
import java.util.random.RandomGeneratorFactory;

/** Random generators by their names, the calendars of Thailand and Japan, and a password sent as a digest. */
public class MoreServices {
    private static String md5(String text) throws Exception {
        return HexFormat.of().formatHex(MessageDigest.getInstance("MD5").digest(text.getBytes()));
    }

    private static String part(String header, String name) {
        return header.replaceAll(".*[ ,]" + name + "=\"?([^\",]*).*", "$1");
    }

    public static void main(String[] args) throws Exception {
        RandomGeneratorFactory.all().sorted((a, b) -> a.name().compareTo(b.name())).forEach(factory -> System.out.println(
                factory.name() + " " + factory.group() + " " + factory.stateBits() + " " + factory.equidistribution() + " "
                        + factory.isSplittable() + factory.isJumpable() + factory.isStatistical() + factory.isStochastic()));
        for (String name : new String[] {"L32X64MixRandom", "L128X1024MixRandom", "Xoroshiro128PlusPlus", "Random", "SplittableRandom"}) {
            RandomGenerator random = RandomGeneratorFactory.of(name).create(42);
            System.out.println(name + " " + random.nextInt() + " " + random.nextLong(100) + " " + random.nextDouble() + " "
                    + random.nextGaussian() + " " + random.ints(3, 0, 10).sum());
        }
        System.out.println(RandomGenerator.of("L64X256MixRandom").nextInt(1, 2) + " " + RandomGenerator.getDefault().getClass());
        SplittableGenerator splittable = SplittableGenerator.of("L64X128MixRandom");
        System.out.println(splittable.split() != null);
        try {
            RandomGenerator.of("Dice");
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }

        TimeZone zone = TimeZone.getTimeZone("UTC");
        for (String tag : new String[] {"th-TH", "ja-JP-u-ca-japanese", "en"}) {
            Calendar calendar = Calendar.getInstance(zone, Locale.forLanguageTag(tag));
            calendar.setTimeInMillis(1_767_312_000_000L);
            System.out.println(calendar.getClass().getSimpleName() + " " + calendar.getCalendarType() + " " + calendar.get(Calendar.ERA)
                    + " " + calendar.get(Calendar.YEAR) + " " + calendar.getActualMaximum(Calendar.DAY_OF_YEAR));
            calendar.add(Calendar.YEAR, -40);
            System.out.println(calendar.get(Calendar.ERA) + " " + calendar.get(Calendar.YEAR) + " " + calendar.getTimeInMillis());
        }
        LocalDate day = LocalDate.of(2026, 1, 2);
        System.out.println(JapaneseDate.from(day) + " " + ThaiBuddhistDate.from(day) + " " + MinguoDate.from(day) + " "
                + HijrahDate.from(day));

        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", exchange -> {
            try {
                String sent = exchange.getRequestHeaders().getFirst("Authorization");
                boolean right = false;
                if (sent != null) {
                    String answer = md5(md5("ann:here:secret") + ":n1:" + part(sent, "nc") + ":" + part(sent, "cnonce") + ":auth:"
                            + md5("GET:" + part(sent, "uri")));
                    right = answer.equals(part(sent, "response"));
                }
                byte[] body = String.valueOf(right).getBytes();
                exchange.getResponseHeaders().add("WWW-Authenticate", "Digest realm=\"here\", nonce=\"n1\", qop=\"auth\"");
                exchange.sendResponseHeaders(right ? 200 : 401, body.length);
                exchange.getResponseBody().write(body);
            } catch (Exception e) {
                e.printStackTrace();
            }
            exchange.close();
        });
        server.start();
        System.setProperty("http.auth.digest.reEnabledAlgorithms", "MD5");
        Authenticator.setDefault(new Authenticator() {
            @Override
            protected PasswordAuthentication getPasswordAuthentication() {
                System.out.println(getRequestingScheme() + " " + getRequestingPrompt());
                return new PasswordAuthentication("ann", "secret".toCharArray());
            }
        });
        URI address = URI.create("http://127.0.0.1:" + server.getAddress().getPort() + "/a?b=c");
        HttpURLConnection connection = (HttpURLConnection) address.toURL().openConnection();
        System.out.println(connection.getResponseCode() + " " + new String(connection.getInputStream().readAllBytes()));
        server.stop(0);
    }
}
