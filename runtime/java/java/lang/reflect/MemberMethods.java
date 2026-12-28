package java.lang.reflect;

import java.util.Set;

/** Calls of <code>Member</code>, which classes of the runtime implement. See the README of these sources. */
final class MemberMethods {
    static Set<AccessFlag> accessFlags(Member member) {
        return member instanceof Field field ? FieldMethods.accessFlags(field)
                : member instanceof Executable executable ? ExecutableMethods.accessFlags(executable)
                : member.accessFlags();
    }
}
