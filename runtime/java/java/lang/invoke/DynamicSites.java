package java.lang.invoke;

/** Links the call sites of <code>invokedynamic</code> instructions whose bootstrap method the compiler does not know. */
final class DynamicSites {
    private DynamicSites() {}

    static MethodHandle link(
            MethodHandles.Lookup caller, MethodHandle bootstrap, String name, MethodType type, Object[] constants) {
        Object[] arguments = new Object[constants.length + 3];
        arguments[0] = caller;
        arguments[1] = name;
        arguments[2] = type;
        System.arraycopy(constants, 0, arguments, 3, constants.length);
        CallSite site;
        try {
            site = (CallSite) bootstrap.invokeWithArguments(arguments);
        } catch (LinkageError e) {
            return failed(type, e);
        } catch (Error e) {
            // As on the JVM, the next call tries again.
            throw e;
        } catch (Throwable e) {
            return failed(type, new BootstrapMethodError("bootstrap method initialization exception", e));
        }
        RuntimeException problem;
        if (site == null) {
            problem = new ClassCastException("CallSite bootstrap method failed to produce an instance of CallSite");
        } else if (!site.type().equals(type)) {
            problem = new WrongMethodTypeException(site.getTarget() + " should be of type " + type);
        } else {
            return site.dynamicInvoker();
        }
        return failed(type, new BootstrapMethodError("CallSite bootstrap method initialization exception", problem));
    }

    /** Every call of a site that cannot be linked throws an error like the first one, which alone has a cause. */
    private static MethodHandle failed(MethodType type, Error error) {
        return new MethodHandle(type) {
            private boolean isKnown;

            @Override
            Object call(Object[] args) {
                Error again = isKnown && error.getClass() == BootstrapMethodError.class
                        ? new BootstrapMethodError(error.getMessage())
                        : error;
                isKnown = true;
                throw again;
            }
        };
    }
}
