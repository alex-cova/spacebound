package org.springframework.core.io.support;

import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.List;
import java.util.Properties;

/** Reads the factory names that a resource lists and makes their objects by reflection. */
public class SpringFactoriesLoader {
    private final ClassLoader loader;

    private SpringFactoriesLoader(ClassLoader loader) {
        this.loader = loader;
    }

    public static SpringFactoriesLoader forDefaultResourceLocation() {
        return new SpringFactoriesLoader(SpringFactoriesLoader.class.getClassLoader());
    }

    public <T> List<T> load(Class<T> type) {
        List<T> result = new ArrayList<>();
        try {
            Enumeration<URL> urls = loader.getResources("META-INF/spring.factories");
            while (urls.hasMoreElements()) {
                URL url = urls.nextElement();
                Properties properties = new Properties();
                try (InputStream in = url.openStream()) {
                    properties.load(in);
                }
                for (String name : properties.getProperty(type.getName(), "").split(",")) {
                    name = name.trim();
                    if (name.isEmpty()) continue;
                    var constructor = Class.forName(name, true, loader).getDeclaredConstructor();
                    constructor.setAccessible(true);
                    Object made = constructor.newInstance();
                    result.add(type.cast(made));
                }
            }
        } catch (ReflectiveOperationException | IOException e) {
            throw new IllegalStateException(e);
        }
        return result;
    }
}
