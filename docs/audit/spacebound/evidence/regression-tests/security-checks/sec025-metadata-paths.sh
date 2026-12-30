#!/bin/bash
# SEC-025: local paths that library and pack metadata record.
NAME=sec025; . "$(dirname "$0")/env.sh"
mkdir dep
cat > Lists.java <<'J'
import java.util.ArrayList;

public class Lists {
    public static int size() {
        var list = new ArrayList<String>();
        list.add("a");
        return list.size();
    }
}
J
javac --release 21 -d dep Lists.java || exit 1
run 900 "$SB" lib --cache-dir cache --name l --default-jdk --root 'Lists.size()I' --jdk "$JAVA_HOME" "$W/dep"
python3 -c 'import json;o=json.load(open("l.sbmeta"))["openjdk"];print("javaHome:",o["javaHome"]);print("jmod:    ",o["jmod"])'
run 900 "$SB" pack create --cache-dir cache --name p --default-jdk --jdk "$JAVA_HOME" "$W/dep" --root 'Lists.size()I'
python3 -c 'import json,glob;m=json.load(open(glob.glob("cache/packs/p/*/pack.json")[0]));print("pack inputs:",[i["path"] for i in m["inputs"]])'
