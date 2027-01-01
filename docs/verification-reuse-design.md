# Reusing verification results (design, not implemented)

Every build verifies every reachable method (`analyzeMethod`, about 0.5 s of wall
time and 6.6 CPU s in the Boot body edit of the
[backend audit](backend-performance-audit.md)). In `--dev`, only the modules that
are regenerated use the analysis itself. The rest of the builds pay for the
verdict. This document records what a verdict depends on, why a cached object
does not carry it today, and what reusing it would take. Nothing is implemented.

## What a verdict depends on

`Sources/Analysis/Dataflow.swift` reads:

| Input | Where it is fixed |
|---|---|
| Code, exception handlers, `max_stack`, `max_locals` | the bytes of the class |
| Constant pool entries and descriptors | the bytes of the class |
| Name and superclass of the class itself | the bytes of the class |
| Assignability and joins of reference types | `ClassHierarchy`: `join`, `isAssignable`, `verifies`, `isWidened` |
| The rules | the compiler binary |

It does not read `StackMapTable`, does not resolve members (field types come from
the descriptor in the pool) and does not depend on class initialization. Missing
members and classes are diagnosed by reachability and code generation.

Of these, only the hierarchy can change while the bytes of the class stay. For
every class that it looks up, it reads: whether the class is loaded, its
superclass, its interfaces and whether it is an interface. It also reads
`builtinClassTable`, which is part of the compiler.

## Why a reused object is not a proof

The module index records the facts that code generation read
(`ModuleObjectIndex`, `FactRecorder`). Verification runs before it, on a
hierarchy that records nothing, and code generation does not repeat its joins:
`MethodAnalysis.expanded` starts from the entry frames that verification found.
So a change of a class that only the verifier looked at leaves the facts of a
module as they were.

Three more things depend on all verdicts:

- A method that only reflection or expressions reach and that fails verification
  is left out (`unsupported`, `reflectOmitted`). That set is part of the module
  signature, so it is needed before the index can be asked.
- `--release` inlining (`Inlining.bodies`) and stack allocation (`StackObjects`)
  read the analyses of all methods, not just of regenerated modules.
- A diagnostic has to come out the same, and in the same order, as in a clean
  build.

## A design that would be sound

1. Give each class's verification a `FactRecorder`, through
   `hierarchy.recording`, and keep the verdicts of its methods, including the
   names of the ones that failed, with the digest of the class bytes and the set
   of methods that were verified.
2. Record for each looked-up class a digest of what the verifier can see of it:
   presence, superclass, interfaces, interface flag. This is narrower than
   `Fact.type`, whose answer is about code generation.
3. Key the records by the compiler binary, as the module index is.
4. A class is verified again if any of these differ, if its record is missing,
   damaged or sealed wrongly (`Sealed`), if any of its methods failed, or in a
   build that needs analyses of all methods.
5. A class whose module is regenerated is verified in any case, because code
   generation needs the analysis.
6. `--verify-module-index` also verifies everything and compares the verdicts.

Conservative fallbacks: `--release`, `--lib`, inventory mode, and any build
without a cache directory verify everything.

## Decision

Deferred. The records are persistent proofs, which this phase keeps deferred, and
they need their own format. The gain is at most the 0.5 s of the phase, less the
cost of reading and checking the records, which the module index suggests is not
small (0.61 s for its facts). Measure that cost before building it.

## Tests that exist now

`Tests/CLITests/IncrementalVerificationTests.swift` compares a build that has the
cache of an earlier, valid program with a build without a cache, for a method
body that becomes invalid and for a hierarchy change that makes an unchanged
method invalid.
