package shop;

/** Only META-INF/spring.factories names it. */
public class FeatureImpl implements Feature {
    static {
        System.out.println("FeatureImpl ready");
    }

    private final String prefix = "from resource";

    private FeatureImpl() {
    }

    @Override
    public String describe() {
        return prefix + ": " + helper();
    }

    private String helper() {
        return "ok";
    }
}
