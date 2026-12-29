# Java libraries in Swift apps

`spacebound swift` compiles Java classes to a Swift package with a static library. The app needs no JVM. `examples/swift` is a complete example: `examples/swift/run.sh` builds and runs it.

```sh
spacebound swift --name Soup --export org.jsoup.Jsoup jsoup-1.18.1.jar
```

```swift
// Package.swift: .package(path: "Soup"), and "Soup" as a dependency of the target
import Soup

let page: Document = try Jsoup.parse("<p>See <a href='/a'>this</a>", "https://example.com/")
for link in try page.select("a").array(of: Element.self) {
    print(try link.text()!, try link.attr("abs:href")!)
}
do {
    try page.select("a[")
} catch let error as JavaException {
    print(error.className, error.message ?? "")
}
```

`-O2`, `--jdk`, `--missing-classes`, `--reflection` and the cache options are those of `spacebound build`. `--lib` accepts precompiled `.sbmeta` libraries as inputs. `--target` selects an explicit triple, `--universal` emits arm64 and x86_64 macOS slices in one XCFramework, and `--ios` emits iOS device and simulator slices.

## What Swift sees

`--export` can be repeated. It names:

- **A class**, for its public constructors, methods and fields, those that it inherits and its public member classes. The other classes of the inputs in their types come with it, generic types and declared exceptions included, and so on from there. A subclass that no type names needs an `--export` of its own.
- **One member**, as in `com.example.Text.trim`, for all methods with this name, or with a descriptor, `com.example.Text.trim(Ljava/lang/String;)Ljava/lang/String;`, for one of them. `com.example.Text.new` are the constructors. Swift can have objects of the types that they use, and only the members that an option names.

Only what these reach is compiled. A whole library can be a lot: all of jsoup is 43 MB of code and data without `-O2`, its HTTP client included, and 13 MB if only `Jsoup.parse` and `Document.title` are exported.

Of the JDK's classes, `List`, `Set`, `Map`, `Collection`, `Iterator` and `Iterable` come with their methods. Of the others, such as `java.net.URL`, Swift can have the objects and pass them on. An `--export java.net.URL` adds the members, and the methods of other classes that use it.

The command names what it leaves out, such as a field with the name of a method.

### Types

| Java | Swift |
|---|---|
| `boolean`, `byte`, `short`, `int`, `long` | `Bool`, `Int8`, `Int16`, `Int32`, `Int64` |
| `char` | `UInt16` |
| `float`, `double` | `Float`, `Double` |
| `Integer`, `Boolean` and so on | the same, or `nil` |
| `String` | `String` |
| `byte[]` | `Data` |
| `int[]`, `String[]`, `Element[]`, `int[][]` | `[Int32]`, `[String?]`, `[Element?]`, `[[Int32]?]` |
| a class | a class with the same name and superclass |
| an interface | a class, and a protocol for parameters |
| `Object` | `JavaObject`; as a parameter, any `JavaValue` |

- What can be null is an optional as a parameter, and has a `!` as a result, because nothing in a class file says when Java returns null. `String!` is what Swift makes of C and Objective-C functions like that: use it as a `String`, or compare it with `nil`.
- **Generic signatures** of classes, fields and methods become Swift generics where they can be expressed soundly: `Box<T>`, `Shapes.echo<T>(T)`, and parameterized references such as `Box<String>`. Java's erasure is still the runtime ABI: Swift generic arguments are checked when values are converted, and raw or wildcard uses fall back to `JavaObject`. Generic JDK types such as `List` keep their erased `JavaList` Swift class because the JDK classes are compiled on demand.
- Texts and arrays are copied in both directions. So Swift doesn't see what Java writes to an array that it was given, such as that of `InputStream.read(byte[])`.
- Every method and constructor can throw, since any in Java can. The error is a `JavaException` with the names of the class and its superclasses, the message, the stack trace and the exception's object: `(error.object as? HttpStatusException)?.getStatusCode()`.
- Parameters have no labels, because a class file only has their names after `javac -g` or `-parameters`.
- An instance field is a property. A static one can throw, because its class may have to be initialized: `try TimeUnit.SECONDS`. Only instance fields can be set.
- A class with nothing but static members is an enum.

### Names

A class has its name without the package, and a member class is in the one around it: `Connection.Response`. A class of the JDK gets `Java` in front, as in `JavaList`, and so does one that would hide a type of Swift or Foundation: jsoup's `Range` is `JavaRange`. Two classes with one name have their packages in it, as in `com_example_Text`.

### Objects

- The object stays in Java. Swift has a reference that keeps it alive until the last copy of it is gone. Then the collector can free it. Java objects don't refer to Swift ones, so there are no cycles between the two.
- An object gets the Swift class for its class in Java, or for the closest superclass that Swift has. So `node as? Element` and `switch` work as `instanceof` does. That is so for classes only. For interfaces, and between them and classes, use `as(_:)`: `object.as(JavaList.self)`.
- `as(_:)` also gives Swift values: `object.as(String.self)`, `object.as([String: Int32].self)`. It is `nil` if the object is something else. An `Integer` is an `Int32` and no `Int64`.
- `==` and `hashValue` call `equals` and `hashCode`, and `description` calls `toString`. `isSame(as:)` is Java's `==`.
- References can go to other threads. As in Java, the class of the object says whether threads can share it.

### Closures, interfaces and async

- **Functional interfaces** accept Swift closures in addition to the protocol parameter. A Java method `void run(Runnable r)` has an overload taking `{ ... }`, and Java invokes the closure through a native callback proxy. Closures and delegates may throw; a Swift error becomes a Java `RuntimeException` whose message is its description.
- **Interfaces implemented in Swift**: every exported interface gets a generated `...ProtocolDelegate` with its abstract and default methods. Passing a Swift object conforming to it (or a closure for a functional interface) creates a Java proxy whose methods call the Swift implementation. Default methods are included in the delegate protocol, so the Swift implementation decides their behavior; an interface's default body is not inherited automatically.
- **Concrete classes implemented in Swift**: every exported public non-final, non-abstract class gets a generated `...SubclassDelegate` protocol for the public/protected overridable methods declared by the class and its input superclasses. Static factories `Base.withDelegate(_ delegate:, ...base constructor arguments)` mirror the class's public constructors, create a generated Java subclass whose overridden methods call the Swift delegate, and return a `Base` wrapper. Abstract and final classes are not supported yet, nor are methods inherited only from JDK superclasses (including `Object`).
- **Waiting methods** have `async throws` overloads alongside their synchronous methods. The synchronous call runs on a GCD worker thread (where it can block safely) and resumes the Swift task with the result or error. This covers common wait names such as `await*`, `wait*`, `join`, `sleep`, `take`, `put`, `lock`, `acquire`, `read`, `write`, `connect`, `accept`, and `Future`/`BlockingQueue`/`Semaphore` `get`/`poll`/`offer`/`try*`.
- **Callback lifetime**: the runtime releases the Swift closure/delegate box when the Java proxy is collected by the garbage collector. A callback proxy that Java keeps alive keeps its closure/delegate alive; dropping it lets the next collection release it.
- **Still not supported**: abstract and final Java classes implemented in Swift, and overriding methods inherited only from JDK superclasses.

### Collections and `Object`

Generic types are erased, as they are in Java's class files: `get` of a `List<Element>` returns a `JavaObject`. The comment of a method has its generic types.

```swift
let elements = try list.array(of: Element.self)                     // [Element], a copy
let counts = try map.dictionary(of: String.self, Int32.self)        // [String: Int32], a copy
let first = try list.get(0) as? Element
try list.add("text")                                                // Java's own list, not a copy
try Report.print(["a", "b"], ["key": Int32(1)])                     // a new List and Map in Java
```

An `Object` parameter takes a `JavaValue`: an object, a `String`, a number of one of the types above, a `Bool`, or an array, a set or a dictionary of those. `Int` is not among them, because it could be an `Integer` or a `Long`.

An app in C or C++ can use the header next to the library.

## The library

The package has a static library, in an XCFramework on macOS. All of it is one object that shows only the exported functions to the linker. So the app stays one file, and an app can have several such libraries. Each has a runtime, a heap and static fields of its own, so the objects of one mean nothing to another.

- The runtime starts at the first call.
- Any thread can call, one of Dispatch or of a Swift task too. For Java, it is the same thread at each of its calls, with its `ThreadLocal` values. Between calls it doesn't hold up a collection.
- Each call takes a lock for a moment as it starts and ends. On a Linux cloud machine and with `-O2`, a method that returns a number takes about 25 ns, one that returns an object 60 ns, and each element of `array(of:)` 250 ns. A short call takes about 450 ns while three other threads do nothing but call as well.
- `System.exit` ends the app after the shutdown hooks, as it does in an app with a JVM. If the app ends by itself, the hooks don't run. Running out of memory and calling a JDK method that the runtime lacks also end the app, with a message.

### How it works

- For each constructor, instance method and field, the compiler gets a static method in bytecode that uses it (`BridgeClass`). In a stack trace, they are the lines with `spacebound.swift`, where Swift called. These are what the C functions call. So reachability, class initialization and the choice of the method by the object's class are those of any Java call.
- A reference is a small struct outside of the heap (`sb_library.h`). The collector starts from all of them, and corrects them when it moves objects. To give one back is one atomic operation, so Swift can do that on any thread at any time, also during a collection.

## Not yet

- Abstract and final Java classes implemented in Swift, and overriding methods inherited only from JDK superclasses.

`scripts/check-swift.sh` tests all of this against the JVM, including closures, interface delegates, generic types, async waiting methods, `--lib`, universal macOS slices and `--ios` package generation where the SDKs exist. On Linux, the package is an artifact bundle and needs no linker-path `unsafeFlags` or `objcopy` on `PATH`; it requires Swift 6.2 or newer for SE-0482.
