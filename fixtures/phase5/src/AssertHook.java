/// Same `$assertionsDisabled` idiom as JDK nested classes (`JULWrapper.<clinit>`).
public class AssertHook {
    static final boolean $assertionsDisabled;

    static {
        $assertionsDisabled = !AssertHook.class.desiredAssertionStatus();
    }

    public static void main(String[] args) {
        System.out.println($assertionsDisabled);
    }
}