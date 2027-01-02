# Cache writes: design

Design only. Nothing here is implemented, and each change of a persistent format needs approval first.

## What a body edit writes

From [`development-evidence/backend-phase/cache-writes.json`](development-evidence/backend-phase/cache-writes.json)
(macOS), one edit of a method body writes 59.96 MB:

| Artifact | MB |
|---|---|
| Reachability snapshot | 26.93 |
| Objects: the edited class, and the launcher object with the resource image | 24.69 |
| Layout shapes | 2.75 |
| Reachability manifest | 2.68 |
| Module index and link stamp | 2.34 |
| Build record and digests | 0.58 |

## What is in a snapshot

Measured on 2027-01-01 with the snapshot of `fixtures/aot` on Spring Boot 4.0, which is larger than the program above
(30,166 classes, 77.4 MB):

| Part | MB | Changes on a body edit |
|---|---|---|
| An identity for each class of the inputs | 5.3 | the edited class |
| The class files of the application (297) | 1.1 | the edited class |
| Classes that the first search loaded | 1.8 | no |
| Four search results | 17.3 each, 69.2 | usually none |

The third and fourth results are the same bytes. The second and third each have about 8 MB, in content-defined chunks
of about 8 KB, that no earlier result has. zlib at level 1 makes the four results 16.1 MB, and the file 18.4 MB.

A body edit that changes nothing that reachability sees takes the earlier results, and writes them again unchanged
(`ReachabilitySnapshot.reuse` encodes a result anew only if it `moved`).

## Proposals

| | Change | Snapshot write on a body edit, this program | Cost |
|---|---|---|---|
| A | Compress the file with zlib level 1 | 77 to 18 MB | Time to compress and expand, not yet measured. One file, as now |
| B | Each result in its own file, named by its digest. The snapshot holds the digests | 77 to about 8 MB | Reads stay the same. Files that nothing names have to be removed |
| C | B, and the identities as their own file by digest, with a small file of those that differ | 77 to about 1 MB | Reading replays the differences; they have to be folded in at some size |

A and B together would write about 2 MB. **B first**: it saves most, keeps the codec of a result, and also stores
equal results once. Then measure whether A is worth its time on top.

### B in detail

- `reachability/results/<sha256>.bin`, sealed like the other files. Written to a temporary name and renamed, so a
  reader sees a whole file or none.
- The snapshot format gets a new version number, and a call holds the digest in place of the bytes. A reader of the
  old version number treats the file as absent, and builds as if there were none.
- A result that is missing or whose digest differs: the same, as if there were no snapshot.
- Results count towards the size limit of the cache. `prune` removes one by age like any object; a snapshot that
  names it is then unusable, which costs one full search.
- Checks: `--verify-reachability` on every edit kind of `writes.py`, `check-phase8.sh`, `check-shared-cache.py`, two
  builds of one program at once, and a build killed between the two writes.

## The resource image

The launcher object carries every resource of the program, and most of the 24.69 MB of objects is this one file.
Splitting the image into chunks, each its own object, would leave an edit with only the chunks it changes. It needs
the linker to keep their order and the runtime to read across them, and it changes no cache format, only the shape of
objects. Measure first how much of the 24.69 MB the image is.

## Not proposed

Updating the layout shapes, manifest or link stamp in place or by delta: 7 MB together, and each needs its own
recovery after an interrupted write.
