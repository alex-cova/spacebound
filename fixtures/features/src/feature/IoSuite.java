package feature;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.io.FileWriter;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;

/** File read/write via `java.io` and `java.nio.file`. */
final class IoSuite {
    static void run() {
        try {
            legacyFile();
            nioFile();
        } catch (IOException e) {
            System.out.println("io:fail " + e.getClass().getSimpleName());
        }
    }

    static void legacyFile() throws IOException {
        File f = File.createTempFile("spacebound-features-", ".txt");
        try {
            try (FileWriter w = new FileWriter(f)) {
                w.write("line-a");
            }
            try (BufferedReader r = new BufferedReader(new FileReader(f))) {
                String line = r.readLine();
                System.out.println("io:legacy " + (line != null ? line.length() : -1));
            }
        } finally {
            if (!f.delete()) {
                System.out.println("io:del 0");
            }
        }
    }

    static void nioFile() throws IOException {
        Path p = Files.createTempFile("spacebound-features-nio-", ".bin");
        try {
            byte[] data = new byte[] {3, 1, 4};
            Files.write(p, data);
            byte[] back = Files.readAllBytes(p);
            int sum = 0;
            for (byte b : back) {
                sum += b & 0xff;
            }
            System.out.println("io:nio " + sum);
            System.out.println("io:enc " + StandardCharsets.UTF_8.name().length());
        } finally {
            Files.deleteIfExists(p);
        }
    }
}