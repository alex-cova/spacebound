import java.io.BufferedReader;
import java.io.File;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/** Programs that this one starts. */
public class Processes {
    private static String text(java.io.InputStream in) throws IOException {
        return new String(in.readAllBytes());
    }

    public static void main(String[] args) throws Exception {
        Process echo = new ProcessBuilder("echo", "a b", "", "\u00e9").start();
        System.out.println(text(echo.getInputStream()) + echo.waitFor() + " " + echo.exitValue() + " " + echo.isAlive());

        Process cat = new ProcessBuilder("cat").start();
        try (var writer = cat.outputWriter()) {
            writer.write("one\ntwo\n");
        }
        try (BufferedReader reader = cat.inputReader()) {
            System.out.println(reader.lines().toList());
        }
        System.out.println(cat.waitFor(10, TimeUnit.SECONDS));

        Path directory = Files.createTempDirectory("processes").toRealPath();
        ProcessBuilder shell = new ProcessBuilder("sh", "-c", "pwd; echo $GREETING $HOME; echo wrong >&2; exit 3");
        Map<String, String> environment = shell.environment();
        environment.put("GREETING", "hello");
        environment.remove("HOME");
        shell.directory(directory.toFile());
        Process process = shell.start();
        System.out.println(text(process.getInputStream()).replace(directory.toString(), "directory") + text(process.getErrorStream())
                + process.waitFor() + " " + process.info().command().isPresent());

        shell.redirectErrorStream(true);
        process = shell.start();
        System.out.println(text(process.getInputStream()).lines().skip(1).toList() + " " + process.onExit().get().exitValue());

        File out = directory.resolve("out").toFile();
        process = new ProcessBuilder("sh", "-c", "read line; echo got $line").redirectInput(
                Files.writeString(directory.resolve("in"), "from a file\n").toFile()).redirectOutput(out).start();
        process.waitFor();
        process = new ProcessBuilder("echo", "more").redirectOutput(ProcessBuilder.Redirect.appendTo(out)).start();
        process.waitFor();
        System.out.println(Files.readString(out.toPath()));

        Process sleeper = new ProcessBuilder("sleep", "60").start();
        System.out.println(sleeper.isAlive() + " " + sleeper.waitFor(50, TimeUnit.MILLISECONDS) + " "
                + sleeper.toHandle().isAlive() + " " + (sleeper.pid() > 0) + " " + sleeper.supportsNormalTermination());
        System.out.println(ProcessHandle.current().children().anyMatch(sleeper.toHandle()::equals) + " "
                + sleeper.children().count() + " " + sleeper.toHandle().parent().equals(java.util.Optional.of(ProcessHandle.current()))
                + " " + ProcessHandle.allProcesses().anyMatch(ProcessHandle.current()::equals));
        ProcessHandle.Info info = sleeper.info();
        System.out.println(info.command().orElse("").replaceAll(".*/", "") + " " + List.of(info.arguments().get()) + " "
                + info.user().equals(ProcessHandle.current().info().user()) + " " + info.startInstant().isPresent() + " "
                + info.totalCpuDuration().isPresent() + " " + info.commandLine().get().replaceAll(".*/", ""));
        try {
            sleeper.exitValue();
        } catch (IllegalThreadStateException e) {
            System.out.println(e);
        }
        sleeper.destroy();
        System.out.println(sleeper.waitFor() + " " + sleeper.isAlive());
        sleeper = new ProcessBuilder("sleep", "60").start();
        System.out.println(sleeper.destroyForcibly().waitFor());

        for (String name : List.of("no-such-program", "/no/such", "/tmp")) {
            try {
                new ProcessBuilder(name).start();
            } catch (IOException e) {
                System.out.println(e + " | " + e.getCause());
            }
        }
        try {
            new ProcessBuilder("echo").directory(new File("/no/such")).start();
        } catch (IOException e) {
            System.out.println(e);
        }
        Process exec = Runtime.getRuntime().exec(new String[] {"sh", "-c", "echo $ONLY"}, new String[] {"ONLY=this"});
        System.out.println(text(exec.getInputStream()));

        List<ProcessBuilder> pipeline = List.of(new ProcessBuilder("printf", "b\\na\\nb\\n"), new ProcessBuilder("sort"),
                new ProcessBuilder("uniq", "-c"));
        List<Process> all = ProcessBuilder.startPipeline(pipeline);
        System.out.println(text(all.get(2).getInputStream()).replaceAll(" +", " "));

        List<Process> many = new ArrayList<>();
        for (int i = 0; i < 20; i++) {
            many.add(new ProcessBuilder("sh", "-c", "exit " + i).start());
        }
        int sum = 0;
        for (Process one : many) {
            sum += one.waitFor();
        }
        System.out.println(sum);
        ProcessHandle self = ProcessHandle.current();
        System.out.println(self.isAlive() + " " + (self.pid() > 1) + " " + self.parent().isPresent() + " "
                + self.equals(ProcessHandle.of(self.pid()).get()) + " " + ProcessHandle.of(999999999L).isPresent());
        new ProcessBuilder("echo", "to the same output").inheritIO().start().waitFor();
    }
}
