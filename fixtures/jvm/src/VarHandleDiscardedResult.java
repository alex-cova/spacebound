// A VarHandle access whose result is ignored: javac compiles the call with a void
// return type (the method is signature polymorphic), e.g. COUNT.getAndAdd(this, 1);
import java.lang.invoke.*;

public class VarHandleDiscardedResult {
    int count;
    static int total;
    static final VarHandle COUNT;
    static final VarHandle TOTAL;
    static final VarHandle NUMBERS = MethodHandles.arrayElementVarHandle(int[].class);
    static {
        try {
            COUNT = MethodHandles.lookup().findVarHandle(VarHandleDiscardedResult.class, "count", int.class);
            TOTAL = MethodHandles.lookup().findStaticVarHandle(VarHandleDiscardedResult.class, "total", int.class);
        }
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
        COUNT.get(r);
        TOTAL.getAcquire();
        int[] numbers = new int[2];
        NUMBERS.get(numbers, 1);
        try { NUMBERS.get(numbers, 2); }
        catch (ArrayIndexOutOfBoundsException e) { System.out.println("out of bounds"); }
        try { COUNT.get((VarHandleDiscardedResult) null); }
        catch (NullPointerException e) { System.out.println("null receiver"); }
        System.out.println("done " + r.count);
    }
}
