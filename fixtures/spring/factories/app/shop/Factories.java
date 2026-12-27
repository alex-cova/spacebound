package shop;

import java.util.List;
import org.springframework.core.io.support.SpringFactoriesLoader;

/** Loads a factory class that no bytecode names. */
public class Factories {
    public static void main(String[] args) {
        List<Feature> features = SpringFactoriesLoader.forDefaultResourceLocation().load(Feature.class);
        for (Feature feature : features) {
            System.out.println(feature.describe());
        }
    }
}
