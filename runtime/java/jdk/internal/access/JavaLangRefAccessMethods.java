package jdk.internal.access;

import java.lang.ref.ReferenceMethods;
import java.lang.ref.ReferenceQueue;

/** No thread waits for cleared references, and there are no finalizers. */
final class JavaLangRefAccessMethods {
    private JavaLangRefAccessMethods() {}

    static void startThreads(JavaLangRefAccess self) {}

    static boolean waitForReferenceProcessing(JavaLangRefAccess self) {
        return ReferenceMethods.processPending();
    }

    static void runFinalization(JavaLangRefAccess self) {}

    static <T> ReferenceQueue<T> newNativeReferenceQueue(JavaLangRefAccess self) {
        return new ReferenceQueue<>();
    }
}
