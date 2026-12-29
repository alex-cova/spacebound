import sun.text.Normalizer;

/**
 * Writes runtime/sb_jdk21_combining.h, the combining classes that the case rules of
 * Lithuanian, Turkish and Azeri ask for. Run with JDK 21:
 * java --add-exports java.base/sun.text=ALL-UNNAMED scripts/GenerateCombiningClasses.java
 *     > runtime/sb_jdk21_combining.h
 */
public class GenerateCombiningClasses {
    public static void main(String[] args) {
        System.out.println("// Generated from JDK " + System.getProperty("java.version")
                + " by scripts/GenerateCombiningClasses.java. Do not edit.");
        System.out.println("// Ranges of code points whose combining class is not 0: {first, last, is it 230}.");
        System.out.println("static const int sb_combining[][3] = {");
        int first = -1, kind = 0;
        for (int c = 0; c <= Character.MAX_CODE_POINT + 1; c++) {
            int cc = c > Character.MAX_CODE_POINT ? 0 : Normalizer.getCombiningClass(c);
            int next = cc == 0 ? 0 : cc == 230 ? 2 : 1;
            if (next != kind) {
                if (kind != 0) {
                    System.out.printf("    {0x%X, 0x%X, %d},%n", first, c - 1, kind == 2 ? 1 : 0);
                }
                first = c;
                kind = next;
            }
        }
        System.out.println("};");
    }
}
