package sun.security.util;

import java.util.Optional;

/**
 * The JDK's class looks for a domain in a list that a JDK has, to refuse
 * certificates for all of `*.com`. No such list is part of a program.
 */
public interface RegisteredDomain {
    enum Type { ICANN, PRIVATE }

    String name();

    Type type();

    String publicSuffix();

    static Optional<RegisteredDomain> from(String domain) {
        return Optional.empty();
    }
}
