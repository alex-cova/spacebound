# Java libraries in Swift apps

`spacebound swift` compiles Java methods to a Swift package with a static library. The app needs no JVM. `examples/swift` is a complete example: `examples/swift/run.sh` builds and runs it.

```sh
spacebound swift --name TextTools --export com.example.Text text.jar
```

```swift
// Package.swift: .package(path: "TextTools"), and "TextTools" as a dependency of the target
import TextTools

let slug: String = try Text.slug("Crème Brûlée!")
do {
    print(try Text.parse("twelve"))
} catch let error as JavaException {
    print(error.className, error.message ?? "")
}
```

`-O2`, `--jdk`, `--missing-classes`, `--reflection` and the cache options are those of `spacebound build`.

## What Swift sees

`--export` names a class, a method or, with a descriptor as in `com.example.Text.trim(Ljava/lang/String;)Ljava/lang/String;`, one overload. It can be repeated. Only what these methods reach is compiled. Of a class, the public static methods count whose types are in the table; the command names those that it leaves out.

| Java | Swift |
|---|---|
| `boolean`, `byte`, `short`, `int`, `long` | `Bool`, `Int8`, `Int16`, `Int32`, `Int64` |
| `char` | `UInt16` |
| `float`, `double` | `Float`, `Double` |
| `String` | `String?` as a parameter, `String!` as a result |
| `byte[]` | `Data?` as a parameter, `Data!` as a result |

- A class becomes an enum with static methods. Its name has no package, unless two classes would then have the same one.
- Parameters have no labels, because a class file only has their names after `javac -g` or `-parameters`.
- Every method can throw, since any Java method can. The error is a `JavaException` with the names of the class and its superclasses, the message and the stack trace.
- Java may return null, and nothing in the class file says when. `String!` is what Swift makes of C and Objective-C functions like that: use it as a `String`, or compare it with `nil`.
- Texts and bytes are copied in both directions.

An app in C or C++ can use the header next to the library.

## The library

The package has a static library, in an XCFramework on macOS. All of it is one object that shows only the exported functions to the linker. So the app stays one file, the linker leaves out what isn't used, and an app can have several such libraries. Each has a runtime, a heap and static fields of its own.

- The runtime starts at the first call.
- Any thread can call, one of Dispatch or of a Swift task too. For Java, it is the same thread at each of its calls, with its `ThreadLocal` values. Between calls it doesn't hold up a collection.
- Each call takes a lock for a moment as it starts and ends. On a Linux cloud machine, a call with an `int` takes about 20 ns, and about 450 ns while three other threads do nothing but call as well.
- `System.exit` ends the app after the shutdown hooks, as it does in an app with a JVM. If the app ends by itself, the hooks don't run. Running out of memory and calling a JDK method that the runtime lacks also end the app, with a message.

## Not yet

- Java objects in Swift, so also instance methods, constructors, collections and arrays other than `byte[]`. A static method in Java can keep the objects and give out numbers for them.
- Calls from Java to Swift.
- iOS, and one package for both arm64 and x86_64 Macs.
- `--lib`. All Java code of a library comes from the inputs.

On Linux, the package works by path only, because it names a directory to the linker, and `objcopy` has to be on `PATH`. `scripts/check-swift.sh` tests all of this against the JVM.
