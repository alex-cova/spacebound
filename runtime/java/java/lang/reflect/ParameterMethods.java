package java.lang.reflect;

import java.lang.annotation.Annotation;
import java.util.Set;

/** Methods of <code>Parameter</code> that the runtime does not have. See the README of these sources. */
final class ParameterMethods {
    static Set<AccessFlag> accessFlags(Parameter parameter) {
        return AccessFlag.maskToAccessFlags(parameter.getModifiers(), AccessFlag.Location.METHOD_PARAMETER);
    }

    static AnnotatedType getAnnotatedType(Parameter parameter) {
        Executable executable = parameter.getDeclaringExecutable();
        Parameter[] parameters = executable.getParameters();
        int index = 0;
        while (!parameters[index].equals(parameter)) {
            index++;
        }
        return executable.getAnnotatedParameterTypes()[index];
    }

    static <T extends Annotation> T[] getAnnotationsByType(Parameter parameter, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(parameter, type);
    }

    static <T extends Annotation> T[] getDeclaredAnnotationsByType(Parameter parameter, Class<T> type) {
        return AccessibleObjectMethods.annotationsByType(parameter, type);
    }
}
