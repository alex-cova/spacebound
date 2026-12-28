package com.sun.management.internal;

/**
 * Methods that replace native ones of <code>DiagnosticCommandImpl</code>. There is no such bean, because there are no
 * commands, so nothing calls these. See the README of these sources.
 */
final class DiagnosticCommandImplMethods {
    static void setNotificationEnabled(DiagnosticCommandImpl commands, boolean enabled) {}

    static String[] getDiagnosticCommands(DiagnosticCommandImpl commands) {
        return new String[0];
    }

    static DiagnosticCommandInfo[] getDiagnosticCommandInfo(DiagnosticCommandImpl commands, String[] names) {
        return new DiagnosticCommandInfo[0];
    }

    static String executeDiagnosticCommand(DiagnosticCommandImpl commands, String command) {
        throw new UnsupportedOperationException("Spacebound has no diagnostic commands");
    }
}
