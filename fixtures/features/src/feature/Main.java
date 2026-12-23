package feature;

/** Runs every in-reach catalogue suite; prints deterministic tagged lines. */
public final class Main {
    public static void main(String[] args) {
        FieldsSuite.run();
        BranchSuite.run();
        PrimitivesSuite.run();
        FloatDoubleSuite.run();
        CastSuite.run();
        ReturnWideSuite.run();
        StackSuite.run();
        BitwiseSuite.run();
        BooleanSuite.run();
        ControlFlowSuite.run();
        SwitchSuite.run();
        TypesSuite.run();
        OopSuite.run();
        NestingSuite.run();
        NestmatesSuite.run();
        FunctionalSuite.run();
        LambdaEdgeSuite.run();
        ArraysSuite.run();
        MultiDimSuite.run();
        ExceptionsSuite.run();
        ExceptionHeavySuite.run();
        NativeSuite.run();
        SyncSuite.run();
        ThreadSuite.run();
        AtomicSuite.run();
        IoSuite.run();
        SocketSuite.run();
        StringsSuite.run();
        ModernSuite.run();
        ClinitSuite.run();
        if (Main.class.desiredAssertionStatus()) {
            assert sum(1, 2) == 3;
            System.out.println("assert-ok");
        }
        System.out.println("features:done");
    }

    private static int sum(int a, int b) {
        return a + b;
    }
}