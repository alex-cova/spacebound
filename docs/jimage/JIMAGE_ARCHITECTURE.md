# JIMAGE architecture

## One provider per build

`ClassFile/PlatformModules.swift` defines `PlatformModuleProvider`: the modules of one JDK, their classes, their
resources and the data files of the JDK. Nothing above the driver knows the storage format.

- `JImageProvider` reads classes and class-path resources from `lib/modules`, and `conf/` and `lib/` files from the
  same JDK's directory, where the JVM reads them. It gives no file of a module that the image does not have.
- `JModProvider` wraps the JMOD loader, with its earlier behavior.

A build opens one provider from one JDK home, so sources and JDKs cannot mix. A module that the JDK lacks answers
"no"; a file that cannot be read throws.

## The reader

`ClassFile/JImage.swift` follows the format that OpenJDK's `jdk.internal.jimage` reads. It is written anew.

- It reads with `pread`, not `mmap`, so a file that shrinks is an error and not a crash.
- The header, every location and every string are checked when the image is opened; the number of locations must
  be the number that the header counts. Resources are read and expanded one at a time, when asked for.
- Versions 1.0 and 1.1, both byte orders. `META-INF/preview/` entries and entries flagged for preview are hidden, as
  from a JVM without `--enable-preview`.
- Compression is `zip` (system zlib, the `CSystemZlib` module), the only one that `jlink` of JDK 21 and newer writes.
  Sizes are capped before anything is allocated.
- After opening, nothing changes, so reads run in parallel.

Errors are `PlatformError`: `damaged`, `unsupported`, `unreadable` or `unavailable`, with the path.

## Choice of source

`--platform-source auto|jimage|jmod`, on `build`, `watch`, `lib`, `pack create`, `swift` and `jdk-inventory`.

`auto` takes the image. It takes the JMODs only when there is no image, or the image's format or compression is one
that the reader does not know. A damaged image or a failed read is an error: another source would hide it.
(A compression that only some resources use, other than `java/lang/Object`, shows as an error when such a resource is
read.)

## Caches

`platformKeyParts` identifies the JDK in every cache key: the source asked for, and size, modification time and file
number of `release`, `bin/java`, `lib/modules`, the data files and the JMODs. The metadata of a library records the
file and the source that its classes came from (`openjdk.jmod`, `openjdk.platformSource`). The runtime ABI is
unchanged.

## Diagnostics

- A JDK class that is there and cannot be read stops the build, also with `--missing-classes=runtime`.
- A class of a module that the JDK does not have is named with its module. With `--missing-classes=runtime` it
  throws `NoClassDefFoundError`, as that JDK's JVM would.
- A Darwin JDK with a Linux target, or the reverse, is an error.
