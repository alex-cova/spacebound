import java.io.File;
import java.net.URL;
import java.net.URLConnection;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.TimeUnit;

/** When a file of the program was changed: with the file that the program is in. A web server tells its clients. */
public class ResourceTimes {
    public static void main(String[] args) throws Exception {
        URL url = ResourceTimes.class.getResource("words/texts.properties");
        URLConnection connection = url.openConnection();
        long time = connection.getLastModified();
        long now = System.currentTimeMillis();
        System.out.println(time > now - TimeUnit.DAYS.toMillis(365) && time <= now + 1000);
        System.out.println(time == new File(url.toURI()).lastModified());
        System.out.println(time / 1000 == Files.getLastModifiedTime(Path.of(url.toURI())).toMillis() / 1000);
    }
}
