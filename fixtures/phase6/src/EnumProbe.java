/** Loaded enum: getstatic constants and Enum.valueOf on class tokens. */
public final class EnumProbe {
    public static void main(String[] args) {
        Planet p = Planet.MERCURY;
        Planet q = Enum.valueOf(Planet.class, "EARTH");
        System.out.println(p.name());
        System.out.println(q.ordinal());
        System.out.println(p == Planet.MERCURY ? "same-instance" : "diff");
        System.out.println(q == Planet.EARTH ? "valueof-ok" : "valueof-fail");
    }
}