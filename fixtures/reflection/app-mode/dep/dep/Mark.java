package dep;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

@Meta("on-mark")
@Retention(RetentionPolicy.RUNTIME)
public @interface Mark {
    String value();
}
