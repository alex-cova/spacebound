# Incremental reachability: audit and the next stages

A design, not a description of what is built. `incremental-analysis.md` has what
is built. Figures are from the Boot fixture on JDK 21.

## What a search is

A search is the closure of its roots and hints under the actions of the methods
that it reaches. A Boot build has three searches, which together replay about
1.3 million actions for 91,000 methods.

The effect of an action registers something for later, or applies it to what is
there, and mostly both: a virtual site is kept for classes that get objects
afterwards, and applied to those that have them. Performing an action again
changes nothing. The replay of summaries already relies on this and on the
order of actions not changing the closure, and `--verify-reachability` tests
both. Neither is proven for the code as a whole.

## State of `ReachabilitySession`

| State | Examples | To resume |
|---|---|---|
| What the search is given | entries, hints, requirements, options, hooks | From the key of the search |
| In the result | reached methods, classes, initialized classes and those with objects, named classes, reflection, call sites | Kept now |
| Caches over the hierarchy | resolved methods, superclass chains, fact answers, name indexes | Computed on demand |
| What actions registered | virtual sites, objects by root, text calls and searched names, about 25 "the program does X" flags, conditional hints, deferred and pending work, `FrameworkRules`' sets | **Not kept.** All of it comes from performing actions |
| Queues | methods, reflection, annotations, signatures, rescans | Empty at the end |

The fourth row is about 40 fields, and those of `FrameworkRules`. Keeping them
in a file would make each new field a way to resume wrongly. **Do not persist
session state.** Rebuild it by performing actions.

## Where actions come from

Not from a new format. The summaries have the actions of every scanned method,
a build that reuses a result loads them anyway, and decoding them can run in
parallel. Stage 4.2 reads them for the few actions that an edit adds.
Collecting the distinct actions in a cold build was rejected: it means hashing
each action of every first build.

## The size of the snapshot

27 MB for Boot: three results of 7.8 MB, which differ in a few hundred of
91,000 methods, and the class files of the application. Each result is a string
table of 3.3 MB, `foundIn` of 2.1 MB, `methods` of 1.1 MB, reflection
requirements of 0.7 MB and 0.7 MB of everything else.

- One string table for the three results, and the later ones as differences,
  would take about two thirds off.
- `methods` is the keys of `foundIn` and the roots.
- `foundIn` only feeds the paths in diagnostics. It could be left out if a
  build that has diagnostics searched again.

None of this costs the search time: reading and decoding take 0.1 s together.
It is not done.

## Stage 4.3: expanding

For an edit after which each reached method does all that it did, and more that
nothing does yet.

1. Make a session with the classes that the earlier search loaded.
2. Take the actions of the reached methods from their summaries, and of changed
   classes from their old code.
3. Mark the reached methods as scanned, so that enqueuing one does what it does
   to its class and does not queue it.
4. Perform each distinct action once. Then perform the added ones and drain.
   Only methods that were not reached are scanned.
5. Run the proofs about format and pattern strings on the outcome. If they drop
   other calls than before, search as a whole.

What has to be settled first:

- **Cost.** It has to be much cheaper than a search. See the experiment below:
  it is not.
- **Context.** A few actions need their method: text calls, pool scans, calls
  skipped as dead, external classes. Performing them once per distinct payload
  is not enough; they have to be performed for each method that has them.
- **The proofs about strings.** A search starts with nothing dropped and drops
  more until nothing changes. Resuming starts from what was dropped. Both stop
  where the proofs agree with the result, but there can be more than one such
  place: a call that is dropped can hide the format string that would have kept
  it. Until this is settled, search as a whole if a newly reached method has a
  format or pattern call, or passes a string to a call that the proofs read.
- **New members.** An added method can change how calls resolve, which is not
  monotonic. Begin with body edits only. Lambdas add a synthetic method and are
  the most common edit that this leaves out: a private static method with a new
  name changes no resolution, but reflection and lookups by name can see it.

Fall back whenever an old action is gone, a class outside the application
changed, or any of the above is not clear.

## Stage 4.4: contracting

For an edit after which a method no longer does something that it did.

| Approach | Verdict |
|---|---|
| Count how many methods perform each action | **Wrong.** Methods that call each other keep each other's actions after the last call from outside is gone |
| Delete what was derived from the removed action and derive again what has other support | Needs the origin of every derived fact, class state included. That is the state that should not be persisted |
| Condense strongly connected components | The dependencies are not only between methods: a virtual site and a class with objects make an edge together |
| Close again from the roots over what each method does | **Proposed.** Right for cycles by construction, because nothing unreached is visited |

The proposal is the machinery of 4.3 started from the roots instead of from the
old result: walk the reached methods, take the actions of each from its
summary, and perform each distinct action once. It handles removal and addition
alike, with no reverse dependencies and no provenance. It is worth building
only if it is clearly faster than replaying, which is the same experiment.

Several independent paths to a method need no special care in it: the method is
reached while any path is.

## The experiment, and what follows

Each action that a Boot build replayed was timed, apart from whether one with
the same content had come before it in that build:

| Replayed actions | Count | Time |
|---|---|---|
| First | 322,000 | 1.30 s, with class loading in it (0.70 s in the whole build) |
| Repeats | 985,000 | 0.23 s |

Repeats are cheap. Performing distinct actions once saves **at most** 0.23 s of
the 3.5 s that reachability takes, and less in fact: each search has to perform
an action once for itself. What is left of the case for 4.3 and 4.4 is the
finding and checking of summaries, 0.9 s, which they would do in parallel. **A
search can do that in parallel without either of them**, and then nothing about
what it finds changes.

So the recommendation is to build neither now, and instead:

1. Decode the summaries, and check their facts, in parallel ahead of the search,
   as the module index answers its facts. It helps every build that searches.
   At most 0.9 s on Boot; the gain has to be measured.
2. Load the classes that a reused search lists in parallel. It takes 0.57 s now
   and is done one class at a time.

4.3 can be reconsidered if edits that grow a program are common in the fallback
counters, and what is left after these two is large enough to be worth the open
point about the proofs for strings. 4.4 gains nothing over a search as designed.

## Proving added actions without reading summaries

Investigated, not built. The Boot fixture, with an added call that the program
makes elsewhere: 5 added actions in each of three searches, 45,000 summaries
read for each before all are found among 91,000 methods. That costs about
0.23 s in the build: 0.09 s to filter and sort the methods, 0.14 s to find,
decode and check summaries.

### A set of the performed actions

**Correctness.** Let `P` be the actions that a search performed. Its result is
closed under each of them. A reuse adds only actions in `P` and removes none
from any reached method, except the old code of a changed method, which the new
one contains in order. So `P` of the search is still right after any number of
reuses, and is only replaced by a full search. An added action `a` can be
reused if `a` is in `P`. With a digest of 128 bits for each action, a wrong
"yes" takes a collision, which the caches trust SHA-256 not to have. A missing
or damaged set is a reason to read summaries, not to reuse.

`P` must be what the search performed, not what summaries say now: another
program can have replaced a summary. Taken from summaries later, each one needs
its facts checked, as today.

**Size and cost.** A replaying Boot search performs 1.3 million top-level
actions, 320,000 of them distinct: 34 MB encoded, about 5 MB as digests, which
is a fifth more than the snapshot. Encoding each action into a set took 0.55 s.
A cheaper hash would cost less, but every full search would pay it, on the
thread of the search, to save 0.23 s in builds that add a call. Building the
set from summaries in the first build that needs it avoids that and adds a
section to the snapshot.

**Not recommended.** It needs a new part of the persistent format for at most
0.23 s.

### Cheaper: what the build already has

- The second and third search of a build extend the first, so the methods that
  proved the first proof are in their results. Trying those first should remove
  most of two of the three scans, about 0.1 s, with nothing new on disk.
- The sort only makes the counters repeatable. An order kept with the result
  would avoid it.
- Looking actions up in the sets of the result (`methods`, `classes`) needs no
  summaries, but holds only for actions whose whole effect is there. A JDK call
  also has `noteHookEdges`, whose effect is flags of the session that are not
  kept.

## Centralizing what a search reads

`ReachabilityReadsTests` matches source text. To make the compiler enforce it,
the search would have to see class files only through an interface that
records, and `ClassFile`'s pool and code are public to the module that the
search is in. That is a move of about 40 functions behind a new module
boundary, which nothing has yet justified.

A smaller step, worth taking when one of them next changes: the reads of a
class as a whole (whether its constants name a format or pattern method,
whether it finds methods by name, the names of JDK types among them) become one
`Equatable` value with one initializer, used by both the search and
`ReachabilityEffects`. These are the reads that a scan's actions do not cover,
so the ones where a forgotten comparison is most likely.
