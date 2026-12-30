// A VarHandle access whose result is ignored: javac compiles the call with a void
// return type (the method is signature polymorphic), e.g. COUNT.getAndAdd(this, 1);
import java.lang.invoke.*;

public class VarHandleDiscardedResult {
    int count;
    static final VarHandle COUNT;
    static {
        try { COUNT = MethodHandles.lookup().findVarHandle(VarHandleDiscardedResult.class, "count", int.class); }
        catch (ReflectiveOperationException e) { throw new ExceptionInInitializerError(e); }
    }

    public static void main(String[] args) {
        VarHandleDiscardedResult r = new VarHandleDiscardedResult();
        COUNT.getAndAdd(r, 5);
        System.out.println("after getAndAdd " + r.count);
        COUNT.getAndSet(r, 7);
        System.out.println("after getAndSet " + r.count);
        COUNT.compareAndExchange(r, 7, 9);
        System.out.println("after compareAndExchange " + r.count);
        COUNT.getVolatile(r);
        System.out.println("done " + r.count);
    }
}
