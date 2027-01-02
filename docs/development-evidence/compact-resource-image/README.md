# Compact resource image evidence

Reproduce the compatible/compact resource accounting with JDK 27 and a
release-profile compiler:

```bash
export JAVA_HOME=~/.sdkman/candidates/java/27.0.1.0+10-amzn
export PATH="$JAVA_HOME/bin:$PATH"
swift build -c release --build-system native --product spacebound
python3 docs/development-evidence/compact-resource-image/measure.py \
  fixtures/aot/target/aot.jar /tmp/compact-resource-aot
```

`measure.py` runs the same fixture twice, changing only `--resource-mode`.
It records exact executable bytes and the `resources` object emitted by
`--stats-json`, including per-root retention decisions. It does not run the
resulting programs.

For execution checks, run the resulting binaries with the fixture’s normal
endpoint probes from `scripts/check-spring-aot.sh` / `scripts/check-app.sh`.
All measurements in `results.json` use JDK 27 and the same host architecture.
