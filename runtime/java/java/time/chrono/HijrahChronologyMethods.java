package java.time.chrono;

import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.Properties;
import jdk.internal.util.StaticProperty;

/** Replaces methods of HijrahChronology that ask for permissions. */
final class HijrahChronologyMethods {
    private HijrahChronologyMethods() {}

    /** Reads the lengths of the months from the JDK's file, which is in the image. */
    static Properties readConfigProperties(String id, String type) throws IOException {
        String name = "hijrah-config-" + id + "_" + type + ".properties";
        var properties = new Properties();
        try (InputStream file =
                new FileInputStream(
                        StaticProperty.javaHome() + "/classes/java/time/chrono/" + name)) {
            properties.load(file);
        }
        return properties;
    }
}
