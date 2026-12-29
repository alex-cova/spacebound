import java.nio.file.Files;
import java.nio.file.Path;
import java.text.DecimalFormatSymbols;
import java.text.NumberFormat;
import java.util.Arrays;
import java.util.Locale;

/** Parts of java.base that used to abort: file types and the locales of numbers. */
public class LibraryGaps {
    public static void main(String[] args) throws Exception {
        for (String name : new String[] {"a.txt", "a.html", "a.htm", "a.json", "a.png", "a.jpg", "a.pdf", "a.zip",
                "a.csv", "a.xml", "a.js", "a.css", "a.svg", "a.mp4", "a.wasm", "a.md", "a.zzz", "noext", ".hidden"}) {
            System.out.println(name + " " + Files.probeContentType(Path.of(name)));
        }
        for (Locale locale : new Locale[] {Locale.US, Locale.FRANCE, Locale.JAPAN}) {
            System.out.println(Arrays.asList(NumberFormat.getAvailableLocales()).contains(locale)
                    + " " + Arrays.asList(DecimalFormatSymbols.getAvailableLocales()).contains(locale));
        }
    }
}
