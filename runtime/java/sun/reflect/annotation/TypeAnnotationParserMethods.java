package sun.reflect.annotation;

import java.lang.annotation.Annotation;
import java.lang.reflect.AnnotatedElement;
import jdk.internal.reflect.ConstantPool;
import sun.reflect.annotation.TypeAnnotation.LocationInfo;
import sun.reflect.annotation.TypeAnnotation.TypeAnnotationTarget;
import sun.reflect.annotation.TypeAnnotation.TypeAnnotationTargetInfo;

/** The compiler has read the attributes that the JDK's methods parse. See the README of these sources. */
final class TypeAnnotationParserMethods {
    static TypeAnnotation[] parseTypeAnnotations(
            byte[] attribute, ConstantPool pool, AnnotatedElement declaration, Class<?> container) {
        return parseAllTypeAnnotations(declaration);
    }

    static TypeAnnotation[] parseAllTypeAnnotations(AnnotatedElement declaration) {
        Object[] found = found(declaration);
        TypeAnnotation[] all = new TypeAnnotation[found.length / 2];
        for (int i = 0; i < all.length; i++) {
            String[] parts = ((String) found[2 * i]).split(",");
            int[] numbers = new int[parts.length];
            for (int part = 0; part < parts.length; part++) {
                numbers[part] = Integer.parseInt(parts[part]);
            }
            all[i] = new TypeAnnotation(
                    target(numbers[0], numbers[1], numbers[2]), location(numbers), (Annotation) found[2 * i + 1], declaration);
        }
        return all;
    }

    /** Pairs of a place, as numbers with commas, and an annotation. */
    private static native Object[] found(AnnotatedElement declaration);

    private static TypeAnnotationTargetInfo target(int kind, int index, int second) {
        return switch (kind) {
            case 0x00 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.CLASS_TYPE_PARAMETER, index);
            case 0x01 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.METHOD_TYPE_PARAMETER, index);
            case 0x10 -> index == 0xffff ? new TypeAnnotationTargetInfo(TypeAnnotationTarget.CLASS_EXTENDS)
                    : new TypeAnnotationTargetInfo(TypeAnnotationTarget.CLASS_IMPLEMENTS, index);
            case 0x11 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.CLASS_TYPE_PARAMETER_BOUND, index, second);
            case 0x12 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.METHOD_TYPE_PARAMETER_BOUND, index, second);
            case 0x13 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.FIELD);
            case 0x14 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.METHOD_RETURN);
            case 0x15 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.METHOD_RECEIVER);
            case 0x16 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.METHOD_FORMAL_PARAMETER, index);
            case 0x17 -> new TypeAnnotationTargetInfo(TypeAnnotationTarget.THROWS, index);
            default -> throw new IllegalArgumentException("target " + kind);
        };
    }

    private static LocationInfo location(int[] numbers) {
        LocationInfo location = LocationInfo.BASE_LOCATION;
        for (int i = 3; i < numbers.length; i += 2) {
            location = switch (numbers[i]) {
                case 0 -> location.pushArray();
                case 1 -> location.pushInner();
                case 2 -> location.pushWildcard();
                default -> location.pushTypeArg((short) numbers[i + 1]);
            };
        }
        return location;
    }
}
