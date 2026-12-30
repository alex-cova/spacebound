#!/bin/bash
# SEC-003: a default build that reaches NIO stat, on two JDK 21 builds.
NAME=sec003; . "$(dirname "$0")/env.sh"
ORACLE="${ORACLE_JDK21:-$HOME/.sdkman/candidates/java/21.0.11-oracle}"
mkdir src cls
cat > src/Attrs.java <<'J'
import java.nio.file.*;
import java.nio.file.attribute.BasicFileAttributes;

public class Attrs {
    public static void main(String[] args) throws Exception {
        Path p = Files.writeString(Path.of("attrs.txt"), "abc");
        BasicFileAttributes a = Files.readAttributes(p, BasicFileAttributes.class);
        System.out.println(a.size() + " " + a.isRegularFile() + " " + (a.creationTime().toMillis() > 0)
            + " " + (a.lastModifiedTime().toMillis() > 0));
    }
}
J
cat > src/UsesXml.java <<'J'
import javax.xml.parsers.DocumentBuilderFactory;

public class UsesXml {
    public static void main(String[] args) throws Exception {
        System.out.println(DocumentBuilderFactory.newInstance().getClass().getName() != null);
    }
}
J
javac --release 21 -d cls src/*.java || exit 1
for jdk in "$JAVA_HOME" "$ORACLE"; do
  [ -d "$jdk/jmods" ] || { echo "skipped: no jmods at $jdk"; continue; }
  echo "## $(grep -E '^(IMPLEMENTOR|JAVA_RUNTIME_VERSION)=' "$jdk/release" | tr '\n' ' ')"
  for main in Attrs UsesXml; do
    echo "JVM: $(limit 60 "$jdk/bin/java" -cp cls "$main" 2>&1)"
    run 600 "$SB" build --no-cache --jdk "$jdk" --main-class "$main" cls -o "$main.bin"
    [ -x "$main.bin" ] && run 60 "./$main.bin"
    rm -f "$main.bin"
  done
done
