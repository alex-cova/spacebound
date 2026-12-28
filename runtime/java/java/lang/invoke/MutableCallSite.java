package java.lang.invoke;

/** A call site whose target can change. */
public non-sealed class MutableCallSite extends CallSite {
    private MethodHandle target;

    public MutableCallSite(MethodType type) {
        super(type);
        target = uninitialized(type);
    }

    public MutableCallSite(MethodHandle target) {
        super(target.type());
        this.target = target;
    }

    @Override
    public final MethodHandle getTarget() {
        return target;
    }

    @Override
    public void setTarget(MethodHandle newTarget) {
        target = checked(newTarget);
    }

    @Override
    public final MethodHandle dynamicInvoker() {
        return invoker();
    }

    /** Lets every thread see the targets that the sites have now. */
    public static void syncAll(MutableCallSite[] sites) {
        for (MutableCallSite site : sites) {
            java.util.Objects.requireNonNull(site);
        }
        VarHandle.fullFence();
    }
}
