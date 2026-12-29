package com.sun.management.internal;

import com.sun.management.HotSpotDiagnosticMXBean;
import java.io.OutputStream;

/** Methods that replace those of <code>HotSpotDiagnostic</code> which need a JVM. See the README of these sources. */
final class HotSpotDiagnosticMethods {
    static void dumpHeap0(HotSpotDiagnostic diagnostic, String file, boolean live) {
        throw new UnsupportedOperationException("Spacebound does not write heap dumps");
    }

    static void dumpThreads(HotSpotDiagnostic diagnostic, String file, HotSpotDiagnosticMXBean.ThreadDumpFormat format) {
        throw new UnsupportedOperationException("Spacebound does not write thread dumps to a file");
    }

    static void dumpThreads(HotSpotDiagnostic diagnostic, OutputStream out, HotSpotDiagnosticMXBean.ThreadDumpFormat format) {
        throw new UnsupportedOperationException("Spacebound does not write thread dumps to a file");
    }
}
