import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.file.ClosedWatchServiceException;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.SecureDirectoryStream;
import java.nio.file.StandardWatchEventKinds;
import java.nio.file.WatchEvent;
import java.nio.file.WatchKey;
import java.nio.file.WatchService;
import java.nio.file.attribute.UserDefinedFileAttributeView;
import java.util.Set;
import java.util.TreeSet;
import java.util.concurrent.TimeUnit;

/** Changes in directories, extended attributes and the types of files. */
public class FileWatching {
    private static void await(WatchService service, Path directory, WatchEvent.Kind<?> kind, String name) throws Exception {
        long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(40);
        boolean found = false;
        while (!found && System.nanoTime() < end) {
            WatchKey key = service.poll(5, TimeUnit.SECONDS);
            if (key == null) {
                continue;
            }
            for (WatchEvent<?> event : key.pollEvents()) {
                found |= event.kind() == kind && name.equals(String.valueOf(event.context())) && key.watchable().equals(directory);
            }
            key.reset();
        }
        System.out.println(kind + " " + name + " " + found);
    }

    public static void main(String[] args) throws Exception {
        Path directory = Files.createTempDirectory("watched");
        WatchService service = directory.getFileSystem().newWatchService();
        WatchKey key = directory.register(service, StandardWatchEventKinds.ENTRY_CREATE, StandardWatchEventKinds.ENTRY_MODIFY,
                StandardWatchEventKinds.ENTRY_DELETE);
        System.out.println(key.isValid() + " " + service.poll());
        Path file = Files.writeString(directory.resolve("new file"), "one");
        await(service, directory, StandardWatchEventKinds.ENTRY_CREATE, "new file");
        // Later than the time of the first change, on file systems that have only seconds.
        Thread.sleep(1100);
        Files.writeString(file, "two, and longer");
        await(service, directory, StandardWatchEventKinds.ENTRY_MODIFY, "new file");
        Files.delete(file);
        await(service, directory, StandardWatchEventKinds.ENTRY_DELETE, "new file");
        key.cancel();
        System.out.println(key.isValid());
        Thread waiting = new Thread(() -> {
            try {
                service.take();
            } catch (ClosedWatchServiceException | InterruptedException e) {
                System.out.println(e);
            }
        });
        waiting.start();
        Thread.sleep(100);
        service.close();
        waiting.join();
        try {
            directory.register(service, StandardWatchEventKinds.ENTRY_CREATE);
        } catch (ClosedWatchServiceException e) {
            System.out.println(e);
        }

        Path noted = Files.writeString(directory.resolve("noted"), "x");
        UserDefinedFileAttributeView view = Files.getFileAttributeView(noted, UserDefinedFileAttributeView.class);
        System.out.println(view.name());
        if (Files.getFileStore(noted).supportsFileAttributeView(UserDefinedFileAttributeView.class)) {
            view.write("note", ByteBuffer.wrap("text".getBytes()));
            ByteBuffer read = ByteBuffer.allocate(view.size("note"));
            view.read("note", read);
            if (!view.list().contains("note") || !new String(read.array()).equals("text")) {
                System.out.println("wrong attribute");
            }
            view.delete("note");
        }
        Files.copy(noted, directory.resolve("copy"));

        Files.createDirectory(directory.resolve("inner"));
        Files.writeString(directory.resolve("inner/deep"), "deep");
        Set<String> names = new TreeSet<>();
        try (DirectoryStream<Path> entries = Files.newDirectoryStream(directory)) {
            for (Path entry : entries) {
                names.add(entry.getFileName().toString());
            }
            System.out.println(names + " " + entries.getClass().getSimpleName());
        }
        try (DirectoryStream<Path> entries = Files.newDirectoryStream(directory)) {
            if (entries instanceof SecureDirectoryStream<Path> secure) {
                try (SecureDirectoryStream<Path> inner = secure.newDirectoryStream(Path.of("inner"))) {
                    inner.deleteFile(Path.of("deep"));
                }
                secure.deleteDirectory(Path.of("inner"));
                secure.move(Path.of("copy"), secure, Path.of("moved"));
                System.out.println(Files.exists(directory.resolve("moved")) + " " + Files.exists(directory.resolve("inner")));
            }
        }
        for (String name : new String[] {"a.html", "b.json", "c.png", "d.txt", "e.unknown-type"}) {
            System.out.println(name + " " + Files.probeContentType(Path.of(name)));
        }
    }
}
