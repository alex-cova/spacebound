package java.lang;

import java.io.BufferedInputStream;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.InputStream;

/** The field of <code>System</code> for its input. A program that does not use it has no part of it. */
final class StandardInput {
    static volatile InputStream in = new BufferedInputStream(new FileInputStream(FileDescriptor.in));

    private StandardInput() {}
}
