package two;

import java.util.function.Supplier;

/** Has the methods of `one.Base` a second time, except for the one it may override. */
public class Middle extends one.Base implements Opened {
    public String name = "Middle.name";

    String packaged() {
        return "Middle.packaged";
    }

    public String opened(int number) {
        return "Middle.opened " + number;
    }

    @Override
    protected String guarded() {
        return "Middle.guarded<" + super.guarded();
    }

    private String secret() {
        return "Middle.secret";
    }

    public String own() {
        Supplier<String> reference = this::packaged;
        Opened opened = this;
        return packaged() + " " + reference.get() + " " + opened(2) + " " + opened.opened(3) + " " + secret() + " "
                + name + " " + super.name + " " + ((one.Base) this).name;
    }
}
