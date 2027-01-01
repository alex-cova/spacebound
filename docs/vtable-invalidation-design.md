# Vtable numbers and what an edit invalidates (design only)

Nothing here is implemented. A new dispatch ABI or persistent slot allocation
needs approval first.

## How numbers are given

`vtableSlots` (`Codegen/Layout.swift`) lists every dispatched signature of the
program. With a JDK or library numbers, `sharedVtableNumbers`
(`Codegen/VtableNumbers.swift`) lets two signatures share a number when no class
has both. It pins library numbers and the signatures that the runtime looks up,
then colors the rest in order of **how many classes have each**, name second.

A call and every table must agree on a number. Tables are positional arrays in
the module of each class, so the number is in the code of both.

## What one added method does

Adding `int count()` to `OrderService` of the Boot fixture adds no signature:
`count()I` is declared elsewhere. One more class has it, which moves it up the
order, and 6 of 35,462 numbers change (`all`, `bad`, `context`, `count`,
`create`, `find`). Eight modules are regenerated:

| Module | Fact that changed | Object |
|---|---|---|
| `OrderService` | its source | new |
| `ShopController` | number of `all()` | new |
| `java/nio/file/WatchEvent` | number of `context()` | new |
| `sun/nio/fs/AbstractWatchKey$Event` | number of `context()` | new |
| `sun/nio/fs/AbstractWatchKey` | number of `context()` | same |
| `FileWatcher$WatcherThread` | number of `context()` | same |
| `OrderService__BeanDefinitions` | members of `OrderService` | same |
| `ShopController__BeanDefinitions` | members of `OrderService` | same |

`context()` belongs to an interface. Calls go through a dispatch function that
the module of `WatchEvent` defines, so a caller's code has a symbol and no
number (`dispatchTarget` in `Codegen.swift`). The caller still records the
number, because it asks `vtableIndex` before it decides how to call. That this
is why the two `context()` callers come out the same is read from the code; no
test has isolated it.

The objects are always right: they are keyed by their IR. The cost of a stale
fact is generating IR that turns out unchanged.

## Options

### A. Record only that a number exists, where that is all the code uses

Add a fact `hasSlot(name, descriptor)`. Ask it where the answer is yes or no:
the caller of a dispatch function that the owner defines, `definesProxyCall`,
and the `vtableIndex(...) != nil` tests for calls on types that are not loaded.
Ask for the number only where it is written into code.

- Correctness rests on one rule: **code that contains a number records the
  number.** That includes the `linkonce_odr` dispatch function that a caller
  defines when the owner does not, vtables, reflection's `ReflectCalls` and
  proxies. The two questions should be two functions, so that the existence one
  returns no number to write.
- Effect on this edit: 2 of 8 modules are not regenerated. No object changes.
  The gain here is a few milliseconds; it grows with the callers of a widely
  used interface method whose number moves.
- No ABI change. Facts are in the module index, which is keyed by the compiler.

### B. An order that one method does not disturb

Color by name instead of by popularity. One more class having a signature then
leaves the order alone, but a new signature, or a changed set of classes that
share it, can still move others. Tables may get longer, which is what the
popularity order avoids. Neither effect has been measured; both can be, by
computing the two numberings for the fixtures.

Seeding a build with the previous build's numbers would move even less, but
then a clean build and an incremental one give different executables. That
breaks the determinism the caches rely on, and it is persistent allocation.

### C. Numbers that the linker or the runtime fills in

Calls load their number from a symbol, and tables are built by name at start or
by a link step. Module objects would not depend on numbers at all, which would
also help reuse between projects, whose numbers differ with their popularity
counts. It is a new dispatch ABI, adds a load to virtual calls, and needs tables
to be laid out outside the module of their class.

## What any change has to keep

- Call sites, tables, reflection and proxies agree, with shared numbers and
  without (a build with neither JDK nor library numbers uses the sorted list,
  where `slotCount` is a fact too).
- Numbers pinned by libraries and packs stay, and the runtime's signatures keep
  theirs.
- The same inputs give the same numbers, clean or incremental.
- Differential tests: after an edit that renumbers, an incremental build equals
  a clean one and runs like the JVM, including an interface call, a proxy, a
  reflective call and a package-private override.

## Recommendation

Do A when it is wanted for its own sake; it is small and safe but gains little
on this fixture. Measure B before deciding about it. Leave C until numbering is
shown to cost real time in cold builds across projects.
