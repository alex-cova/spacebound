package java.lang.invoke;

/** Holds a method handle, for programs that make call sites themselves. */
public abstract sealed class CallSite permits ConstantCallSite, MutableCallSite, VolatileCallSite {
    private final MethodType type;

    CallSite(MethodType type) {
        this.type = type;
    }

    public MethodType type() {
        return type;
    }

    public abstract MethodHandle getTarget();

    public abstract void setTarget(MethodHandle newTarget);

    public abstract MethodHandle dynamicInvoker();

    /** A target must have the type of the site. */
    MethodHandle checked(MethodHandle target) {
        if (!target.type().equals(type)) {
            throw new WrongMethodTypeException(target + " should be of type " + type);
        }
        return target;
    }

    /** The target before a program sets one. */
    static MethodHandle uninitialized(MethodType type) {
        return new MethodHandle(type) {
            @Override
            Object call(Object[] args) {
                throw new IllegalStateException("uninitialized call site");
            }
        };
    }

    /** Calls the target that the site has at the time of a call. */
    MethodHandle invoker() {
        return new MethodHandle(type) {
            @Override
            Object call(Object[] args) throws Throwable {
                return getTarget().call(args);
            }
        };
    }
}
