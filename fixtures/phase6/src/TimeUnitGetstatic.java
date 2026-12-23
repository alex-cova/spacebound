import java.util.concurrent.TimeUnit;

/** Unloaded JDK enum: builtin TimeUnit metadata + getstatic. */
public final class TimeUnitGetstatic {
    public static void main(String[] args) {
        TimeUnit u = TimeUnit.SECONDS;
        System.out.println(u.ordinal());
        System.out.println(u == TimeUnit.SECONDS ? "timeunit-ok" : "fail");
    }
}