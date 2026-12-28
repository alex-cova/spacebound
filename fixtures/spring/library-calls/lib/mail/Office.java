package mail;

import java.io.IOException;
import java.io.InputStream;
import java.util.Properties;

/** Finds its classes in the file with its name beside it, as some libraries do. */
public class Office {
    public static <T> T standard(Class<T> type) throws IOException, ReflectiveOperationException {
        Properties names = new Properties();
        try (InputStream file = Office.class.getResourceAsStream("Office.properties")) {
            names.load(file);
        }
        return type.cast(Class.forName(names.getProperty(type.getName()), true, Office.class.getClassLoader()).getDeclaredConstructor().newInstance());
    }
}
