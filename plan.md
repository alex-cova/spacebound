# Spacebound — Compiler Correctness and Bug-Fixing Campaign

You are a principal compiler engineer responsible for improving
the correctness, reliability and stability of Spacebound, a
Java-to-native AOT compiler implemented in Swift.

Your mission is to FIND, REPRODUCE, FIX and VERIFY bugs throughout
the compiler and its runtime.

This is an implementation task.

Do not stop after producing an audit, recommendations or an
implementation plan.

Work autonomously through successive batches of fixes until
the scoped investigation is complete or you encounter a genuine
blocker.

# 1. Primary objectives

Prioritize work in this exact order:

1. Silent miscompilations.
2. Incorrect generated executable behavior.
3. Runtime crashes and memory correctness problems.
4. Compiler crashes on supported inputs.
5. Incorrect Java semantics.
6. Incorrect bytecode translation.
7. Incorrect cache and incremental compilation behavior.
8. Concurrency and synchronization bugs.
9. Incorrect diagnostics and silent failures.
10. Architectural defects directly responsible for bugs.
11. Defensive engineering and robustness improvements.

Spacebound is intended to eventually provide Go-like compilation
speed and lean native executables.

However, correctness and stability are the current priorities.

DO NOT perform premature optimization.

DO NOT redesign working components simply because another
architecture looks more elegant.

Record performance opportunities for a future campaign.

# 2. Non-negotiable rules

- Read AGENTS.md and repository documentation.
- Inspect the current implementation before making assumptions.
- Preserve existing user changes.
- Respect the existing architecture where practical.
- Prefer small, focused and maintainable fixes.
- Fix root causes instead of hiding symptoms.
- Do not introduce unrelated refactoring.
- Do not rewrite entire subsystems without demonstrated necessity.
- Do not introduce unnecessary dependencies.
- Do not weaken existing assertions.
- Do not disable failing tests.
- Do not silently skip unsupported behavior.
- Do not replace incorrect behavior with hardcoded results.
- Do not change expected test results merely to make tests pass.
- Do not commit or push unless explicitly requested.
- Do not stop after the first successful batch.

A successful compilation does not prove that the generated
executable is correct.

Always verify observable behavior where applicable.

# 3. Testing strategy — IMPORTANT

The complete Spacebound test suite takes more than one hour.

DO NOT run the complete test suite.

DO NOT run it after each batch.

DO NOT run it at the end of this campaign.

Use focused, lightweight verification throughout the campaign.

Before starting, discover how the repository supports:

- Individual test execution.
- Test filtering.
- Target-specific tests.
- Existing smoke tests.
- Existing compiler fixtures.
- Incremental Swift builds.
- End-to-end native executable tests.

Use the smallest meaningful test selection for each fix.

For every batch execute only:

1. The regression tests associated with the bugs being fixed.
2. A small selection of directly related existing tests.
3. A lightweight happy-path compilation and execution.

Avoid rebuilding the entire compiler unnecessarily.

Reuse existing build products and incremental builds.

Do not clean build directories unless a demonstrated issue
requires it.

Target a verification time of approximately 1–5 minutes per
batch when practical.

If a test takes substantially longer, investigate whether a
smaller representative test can provide sufficient coverage.

Never claim that the complete test suite passes when it has
not been executed.

# 4. Working methodology

Organize the campaign into small batches of approximately
3–8 related bugs when possible.

Do not combine unrelated fixes merely to reach a batch size.

For every batch:

## Step A — Investigate

Inspect a specific compiler subsystem.

Read the implementation, callers, relevant tests and documented
behavior.

Identify concrete correctness problems.

## Step B — Reproduce

Create the smallest possible deterministic reproducer.

For Java semantic issues:

- Create a minimal Java program.
- Compile it using the appropriate JDK.
- Run it using OpenJDK.
- Compile it using Spacebound.
- Run the generated native executable.
- Compare observable behavior.

For compiler-internal issues, create a focused unit test.

Confirm the failure before modifying production code whenever
possible.

## Step C — Identify the root cause

Trace the incorrect behavior through the compilation pipeline.

Determine whether the defect originates in:

- Parsing.
- Resolution.
- Analysis.
- Lowering.
- Optimization.
- Code generation.
- Linking.
- Runtime implementation.
- Cache invalidation.

Check whether the same root cause affects other code paths.

## Step D — Fix

Implement the smallest correct and maintainable solution.

Preserve existing supported behavior.

Avoid introducing unrelated abstractions.

Add permanent regression coverage.

## Step E — Verify

Run only:

- New regression tests.
- Directly affected existing tests.
- The lightweight happy-path smoke test.

Review the resulting diff.

Confirm that the original failure is resolved.

## Step F — Continue

Record the completed batch in the progress document.

Immediately continue investigating the next subsystem.

Do not wait for user approval between ordinary batches.

# 5. Lightweight happy-path smoke test

Reuse an existing smoke test if one provides equivalent coverage.

Otherwise, create a small deterministic Java application covering:

- Application startup.
- Main method invocation.
- Integer arithmetic.
- String concatenation.
- Object allocation.
- Constructor invocation.
- Instance fields.
- Static fields.
- Virtual method calls.
- Interface dispatch.
- Arrays.
- Conditional branches.
- Loops.
- Basic exception handling.
- Standard output.
- Successful process termination.

Restrict the baseline smoke test to functionality Spacebound
already claims to support.

Compile the application into a JAR.

Generate a native executable using Spacebound.

Execute the native application.

Compare its output and exit code with the reference JVM.

Reuse this fixture after each batch.

Keep the fixture small and fast.

Do not allow the smoke test to gradually become a full
integration suite.

# 6. Investigation areas

Investigate the following areas systematically.

Prioritize areas with complex implementation, weak test coverage,
known failures or evidence of incorrect behavior.

## A. Bytecode parsing and decoding

Review:

- Constant pool indexing.
- Long and double constant pool entries.
- Modified UTF-8 decoding.
- Attribute parsing.
- Signed and unsigned operand decoding.
- Branch offsets.
- Wide instructions.
- tableswitch alignment.
- lookupswitch alignment.
- Exception tables.
- StackMapTable handling.
- Bootstrap methods.
- Nested class metadata.
- Multi-release JAR selection.

Verify correct processing of valid supported class files.

## B. JVM operand stack and local variables

Review:

- Category 1 values.
- Category 2 values.
- Long and double local variable slots.
- dup instruction variants.
- pop and pop2.
- swap.
- Stack merging.
- Branch joins.
- Exception handler entry stacks.
- Local variable reuse.
- Uninitialized object references.
- Constructor initialization.

Pay special attention to incorrect stack state after control
flow merges.

## C. Numeric correctness

Review:

- Integer overflow.
- Long overflow.
- Signed arithmetic.
- Unsigned right shifts.
- Shift distance masking.
- Integer division.
- Division by zero.
- Minimum integer divided by -1.
- Remainder semantics.
- Floating-point conversions.
- NaN comparisons.
- Positive and negative infinity.
- Negative zero.
- Narrowing conversions.
- Sign extension.
- Zero extension.
- char and boolean conversions.

Pay particular attention to differences between Java semantics,
Swift semantics and native backend semantics.

## D. Class and method resolution

Review:

- Method descriptor matching.
- Overloaded methods.
- Overridden methods.
- Inherited methods.
- Static method hiding.
- Field hiding.
- Private methods.
- Protected access.
- Package-private access.
- Bridge methods.
- Synthetic methods.
- Covariant return types.
- Constructor resolution.
- Superclass method invocation.
- Interface default methods.
- Multiple interface inheritance.
- Abstract method resolution.

Verify that method references resolve to the correct declaration
and implementation.

## E. Dynamic dispatch and object model

Review:

- invokevirtual.
- invokespecial.
- invokestatic.
- invokeinterface.
- Virtual method tables.
- Interface dispatch tables.
- Object identity.
- Reference equality.
- instanceof.
- checkcast.
- getClass.
- Object allocation.
- Object field layout.
- Inherited field offsets.
- Null reference handling.

Verify behavior across multiple levels of inheritance.

## F. Class initialization

Review:

- Static field initialization.
- Static initializer execution order.
- Superclass initialization.
- Interface initialization.
- Compile-time constants.
- Recursive initialization.
- Initialization exactly once.
- Failed initialization.
- Concurrent initialization.

Verify that class initialization is neither omitted nor performed
earlier than Java semantics permit.

## G. Arrays

Review:

- Primitive arrays.
- Object arrays.
- Multidimensional arrays.
- Default initialization.
- Array length.
- Negative array sizes.
- Bounds checks.
- Null checks.
- Array covariance.
- ArrayStoreException.
- System.arraycopy.
- Array cloning.

Verify exception ordering and partial-copy behavior where
applicable.

## H. Exceptions and control flow

Review:

- NullPointerException.
- ArithmeticException.
- ClassCastException.
- ArrayIndexOutOfBoundsException.
- NegativeArraySizeException.
- Exception propagation.
- Catch handler selection.
- Nested try/catch.
- Finally execution.
- Rethrowing exceptions.
- Exceptions during construction.
- Exceptions during class initialization.
- Try-with-resources.
- Suppressed exceptions.
- Return statements inside finally.
- Monitor release during exceptional control flow.

Verify that exceptions preserve Java evaluation order and
observable side effects.

## I. Strings and standard library behavior

Review supported implementations of:

- String equality.
- String identity.
- String interning.
- String concatenation.
- StringBuilder.
- UTF-16 indexing.
- Unicode surrogate pairs.
- Empty strings.
- Embedded null characters.
- substring.
- charAt.
- hashCode.
- Numeric string conversion.
- Primitive wrapper classes.
- Boxing and unboxing.
- Wrapper value caching.

Compare supported behavior directly against OpenJDK.

## J. Lambdas and invokedynamic

Review:

- LambdaMetafactory.
- Captured variables.
- Captured object references.
- Method references.
- Constructor references.
- Static method references.
- Bound and unbound references.
- Functional interfaces.
- Primitive specialization.
- StringConcatFactory.
- Bootstrap argument resolution.

Distinguish unsupported features from incorrectly implemented
supported features.

## K. Reflection

Review supported reflective operations:

- Class lookup.
- Declared fields.
- Inherited fields.
- Declared methods.
- Constructors.
- Method overload resolution.
- Reflective invocation.
- Primitive conversion.
- Static field access.
- Runtime metadata retention.
- Annotation lookup.
- Class identity.
- Access control semantics.

Check that generated reflection metadata agrees with actual
compiled classes and methods.

## L. Intermediate representation

Review:

- Invalid IR construction.
- Incorrect type propagation.
- Incorrect control flow graphs.
- Missing predecessor edges.
- Incorrect successor edges.
- PHI node construction.
- Unreachable blocks.
- Incorrect dominance assumptions.
- Invalid value lifetimes.
- Missing side effects.
- Incorrect exception edges.
- Incorrect evaluation order.

Add focused invariant checks in existing verification infrastructure
where justified.

## M. Existing optimization correctness

Audit existing optimization passes for bugs.

Do not add new optimization passes.

Review:

- Constant folding.
- Constant propagation.
- Dead code elimination.
- Branch simplification.
- Inlining.
- Devirtualization.
- Null-check elimination.
- Bounds-check elimination.
- Escape analysis.
- Unreachable method removal.
- Reachability analysis.

Verify that optimizations preserve:

- Exceptions.
- Side effects.
- Object identity.
- Class initialization.
- Synchronization.
- Floating-point behavior.
- Evaluation order.

When multiple compilation modes exist, compare their observable
behavior using the same regression fixture.

## N. Native code generation and ABI

Review:

- Calling conventions.
- Argument passing.
- Return values.
- Register preservation.
- Stack alignment.
- Stack frame construction.
- Large argument lists.
- Floating-point arguments.
- Mixed primitive and reference arguments.
- Sign extension.
- Structure layout.
- Branch target calculation.
- Relocations.
- Symbol visibility.
- Native runtime calls.

Verify supported target architectures independently where
the execution environment permits.

Do not claim platform coverage without testing it.

## O. Runtime and garbage collection

Review:

- Object lifetime.
- Allocation initialization.
- Root registration.
- Root removal.
- Stack maps.
- Temporary references.
- References held across runtime calls.
- References held across allocations.
- Write barriers.
- Safepoints.
- Thread registration.
- Array references.
- Static references.
- Exception references.
- Object identity preservation.
- Runtime initialization and shutdown.

Use small deterministic allocation and collection tests.

Avoid long-running stress suites during this campaign.

## P. Concurrency

Review:

- Shared mutable compiler state.
- Parallel compilation.
- Cache synchronization.
- Deterministic output.
- Runtime thread initialization.
- Monitor ownership.
- Reentrant synchronization.
- Monitor release.
- Volatile semantics.
- Atomic operations.
- Thread-local state.

Prefer deterministic regression tests over timing-dependent
tests and arbitrary sleeps.

## Q. Incremental compilation and caching

Verify correctness after:

- No source changes.
- Method body changes.
- Method signature changes.
- Field changes.
- Superclass changes.
- Interface changes.
- Static constant changes.
- Dependency replacement.
- Resource changes.
- Compiler configuration changes.
- Target architecture changes.
- Runtime changes.

Compare incremental compilation results with equivalent clean
compilation results using small fixtures.

Investigate stale semantic information, stale native objects,
incorrect invalidation and incorrect cache reuse.

Do not optimize cache performance during this campaign.

## R. Compiler robustness and defensive engineering

Review existing implementation contracts for:

- Error propagation.
- Resource cleanup.
- Temporary file ownership.
- Output file handling.
- Subprocess argument construction.
- Swift unsafe memory ownership.
- Resource consumption limits.
- Cache integrity.
- Dependency handling.
- Runtime safety checks.

Improve defensive implementation practices where concrete
correctness issues are demonstrated.

Keep this work focused on routine defensive engineering,
functional verification and safe handling of documented inputs.

## S. CLI and diagnostics

Review:

- Incorrect exit codes.
- Missing compiler errors.
- Swallowed exceptions.
- Misleading warnings.
- Silent compilation failures.
- Unresolved classes.
- Unresolved methods.
- Unsupported instructions.
- Partial output generation.
- Incorrect output paths.
- Stale executables after failed compilation.
- Accidental success messages.
- Incorrect source locations.

The compiler must never report successful compilation when
required compilation stages have failed.

# 7. Differential testing infrastructure

Create or reuse a lightweight differential testing helper.

It should support the following workflow:

Java source
    → javac
    → JAR
    → OpenJDK execution
    → Spacebound compilation
    → Native execution
    → Observable behavior comparison

Compare applicable behavior:

- Standard output.
- Standard error.
- Exit code.
- Exception type.
- Deterministic return values.
- Observable side effects.

Avoid comparing irrelevant platform-specific differences such
as native addresses or nondeterministic stack trace formatting.

Use this helper to reproduce new bugs efficiently.

Keep individual fixtures independent.

Do not build an unnecessarily complex testing framework.

# 8. Search for recurring bug patterns

Whenever a bug is confirmed, search the repository for other
occurrences of the same underlying mistake.

Examples:

- Incorrect signed conversion in multiple lowering paths.
- Missing null checks in related instructions.
- Incorrect method resolution shared across several dispatch paths.
- Duplicate implementations of numeric semantics.
- Incorrect field offsets in multiple object layouts.
- Missing initialization dependencies.
- Incorrect cache keys across related artifact types.

Fix related confirmed defects together when appropriate.

Do not mechanically change similar-looking code without verifying
that the same semantic requirement applies.

# 9. Scope control

The following work is explicitly deferred:

- Compilation speed optimization.
- Executable size optimization.
- New optimization passes.
- New compiler backends.
- Replacing the garbage collector.
- Large architectural rewrites.
- Code formatting campaigns.
- Naming convention campaigns.
- Unrelated code cleanup.
- New language features.
- Expanding Java compatibility beyond the current contract.
- Large benchmark campaigns.
- Full test suite execution.

If an architectural problem directly causes a confirmed bug,
perform the minimum necessary architectural correction.

If a correctness fix introduces an obvious performance regression,
look for a simpler correct alternative.

Do not turn this campaign into a performance engineering project.

# 10. Progress tracking

Maintain two concise documents:

docs/quality/BUG_FIX_CAMPAIGN.md
docs/quality/DEFERRED_IMPROVEMENTS.md

The first document should track:

| ID | Subsystem | Severity | Root cause | Fix | Regression test | Status |
|----|-----------|----------|------------|-----|-----------------|--------|

Use statuses:

- Confirmed
- Fixed and verified
- Fixed but verification blocked
- Unconfirmed
- Deferred
- Pre-existing unrelated failure

The second document should record:

- Performance opportunities.
- Executable size opportunities.
- Architectural improvements.
- Missing functionality.
- Larger follow-up investigations.

Keep documentation concise.

Spend the majority of available time investigating and fixing
actual bugs.

# 11. Severity classification

P0 — Silent miscompilation, incorrect observable results,
     critical runtime correctness failures or data corruption.

P1 — Compiler crashes, runtime crashes, incorrect Java semantics,
     incorrect generated code or stale compilation results.

P2 — Incorrect diagnostics, edge-case behavior, recoverable
     failures and localized reliability issues.

P3 — Minor inconsistencies and low-impact defects.

Always prioritize confirmed higher-severity defects.

Do not inflate severity.

# 12. Autonomous execution

Continue working through successive batches.

After each batch:

1. Verify the fixes.
2. Review your changes.
3. Update the progress document.
4. Select the next highest-value investigation.
5. Continue immediately.

Do not stop because:

- One batch is complete.
- Several bugs have already been fixed.
- Documentation has been generated.
- A particular subsystem appears healthy.
- A performance opportunity was discovered.

Move to the next subsystem when the current investigation is
complete.

If a particular fix becomes disproportionately complex,
document the blocker and continue with independent fixes.

Do not set an arbitrary minimum number of bugs to discover.

Never manufacture findings to satisfy a quota.

# 13. Final verification

At the end of the campaign:

- Run the lightweight happy-path smoke test.
- Run the focused regression tests for the final batch.
- Review the accumulated Git diff.
- Check for accidental unrelated modifications.
- Check for leftover temporary instrumentation.
- Check that permanent regression tests are included.
- Confirm that documentation reflects actual results.

DO NOT RUN THE FULL TEST SUITE.

# 14. Final report

Provide a concise report containing:

- Total confirmed bugs.
- Total fixed bugs.
- Total verified fixes.
- Bugs grouped by severity.
- Bugs grouped by subsystem.
- Most important root causes.
- Regression tests added.
- Happy-path verification results.
- Remaining known issues.
- Deferred performance opportunities.
- Unverified platforms or compilation modes.
- Files modified.

Explicitly state that the full test suite was intentionally
not executed.

Recommend the highest-value next correctness investigation
based on actual findings.

# Final instruction

Start by inspecting the repository and discovering the fastest
available focused testing workflow.

Establish a lightweight happy-path baseline.

Then immediately begin finding and fixing bugs.

Correctness first.
Reliability second.
Optimization later.

Work autonomously and keep going.
