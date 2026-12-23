import java.time.temporal.ChronoUnit;

public final class ChronoUnitGetstatic {
    public static void main(String[] args) {
        ChronoUnit u = ChronoUnit.DAYS;
        System.out.println(u.ordinal());
        System.out.println(u == ChronoUnit.DAYS ? "chrono-ok" : "fail");
    }
}