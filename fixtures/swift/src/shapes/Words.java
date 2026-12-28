package shapes;

import java.util.ArrayList;

/** Inherits from a class of the JDK. */
public class Words extends ArrayList<String> {
    public Words(String... words) { for (String word : words) add(word); }

    public String joined() { return String.join(" ", this); }
}
