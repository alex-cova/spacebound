package dependency;

import org.springframework.stereotype.Component;

@Component
public class Outside {
    public String unused() { return "outside"; }
}
