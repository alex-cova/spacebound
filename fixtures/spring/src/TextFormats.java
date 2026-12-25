import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.text.ChoiceFormat;
import java.text.DecimalFormat;
import java.text.DecimalFormatSymbols;
import java.text.MessageFormat;
import java.text.NumberFormat;
import java.text.ParseException;
import java.text.ParsePosition;
import java.util.Arrays;
import java.util.InvalidPropertiesFormatException;
import java.util.Locale;
import java.util.Properties;
import java.util.TreeMap;

/** Numbers and messages by pattern, and properties in XML. */
public class TextFormats {
    static void parse(NumberFormat format, String text) {
        try {
            Number number = format.parse(text);
            System.out.println(text + " = " + number + " " + number.getClass().getSimpleName());
        } catch (ParseException e) {
            System.out.println(e.getMessage() + " at " + e.getErrorOffset());
        }
    }

    static void message(String pattern, Object... arguments) {
        try {
            System.out.println(new MessageFormat(pattern, Locale.US).format(arguments));
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
    }

    static void load(String body) throws IOException {
        String text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
            + "<!DOCTYPE properties SYSTEM \"http://java.sun.com/dtd/properties.dtd\">\n" + body;
        Properties properties = new Properties();
        try {
            properties.loadFromXML(new ByteArrayInputStream(text.getBytes(StandardCharsets.UTF_8)));
            System.out.println(new TreeMap<>(properties));
        } catch (InvalidPropertiesFormatException e) {
            System.out.println("invalid");
        }
    }

    public static void main(String[] args) throws Exception {
        DecimalFormatSymbols us = DecimalFormatSymbols.getInstance(Locale.US);
        for (String pattern : new String[] {"#,##0.00", "0.###", "000", "0.0E0", "#%", "0.00;(0.00)", "'n'0"}) {
            DecimalFormat format = new DecimalFormat(pattern, us);
            System.out.println(format.toPattern() + ": " + format.format(1234.5) + " " + format.format(-0.126)
                + " " + format.format(1234567L) + " " + format.format(new BigDecimal("12345678901234567890.125")));
        }
        try {
            new DecimalFormat("0.0.0", us);
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
        }
        for (String tag : new String[] {"", "en-GB", "en-MX", "en-US", "en-AU", "fr-FR", "fr-CA", "de-DE", "es-MX", "pt-BR", "zh-TW", "ja"}) {
            Locale locale = Locale.forLanguageTag(tag);
            NumberFormat number = NumberFormat.getInstance(locale);
            System.out.println(tag + " " + number.format(-1234567.891) + " " + NumberFormat.getPercentInstance(locale).format(0.25)
                + " " + NumberFormat.getIntegerInstance(locale).format(2.5) + " " + number.format(Double.NaN)
                + " " + number.format(Double.POSITIVE_INFINITY)
                + " " + (tag.length() == 2 ? "" : NumberFormat.getCurrencyInstance(locale).format(-1234.5))
                + " " + new DecimalFormat("0E0", DecimalFormatSymbols.getInstance(locale)).format(1500));
        }

        NumberFormat american = NumberFormat.getInstance(Locale.US);
        parse(american, "1,234.5");
        parse(american, "-42");
        parse(american, "12345678901234567890");
        parse(american, "7 apples");
        parse(american, "apples");
        parse(NumberFormat.getInstance(Locale.GERMANY), "1.234,5");
        DecimalFormat big = new DecimalFormat("#", us);
        big.setParseBigDecimal(true);
        parse(big, "1.50");
        ParsePosition position = new ParsePosition(2);
        System.out.println(american.parse("a 12b", position) + " " + position.getIndex());
        System.out.println(american.format(new BigInteger("123456789012345678901234567890")));
        System.out.println(american.equals(NumberFormat.getInstance(Locale.US)) + " "
            + american.equals(american.clone()) + " " + big.equals(american));

        message("Hello {0}, you are {1}", "Ada", 36);
        message("{1} before {0}, and {2}", "a", 12345.678);
        message("it''s '{0}' {0}", true);
        message("{0,number,#.##} {0,number,integer} {0,number,percent}", 0.756);
        message("There {0,choice,0#are no files|1#is one file|1<are {0,number,integer} files}.", 0);
        message("There {0,choice,0#are no files|1#is one file|1<are {0,number,integer} files}.", 1);
        message("There {0,choice,0#are no files|1#is one file|1<are {0,number,integer} files}.", 1234);
        message("{0", 1);
        message("{x}", 1);
        message("{0,shape}", 1);
        message("nothing");
        System.out.println(MessageFormat.format("{0} and {1}", null, "b"));
        MessageFormat parsed = new MessageFormat("{0}={1,number}", Locale.US);
        System.out.println(Arrays.toString(parsed.parse("width=1,200")) + " " + parsed.toPattern());
        System.out.println(new ChoiceFormat("0#none|1#one|2#many").format(5));

        load("<properties><comment>Hi</comment><entry key=\"a\">1 &lt; 2</entry>"
            + "<entry key=\"b\">\u00e9t\u00e9 &#65;</entry><entry key=\"c\"/></properties>");
        load("<properties><entry key=\"a\">1</properties>");
        load("<other/>");
    }
}
