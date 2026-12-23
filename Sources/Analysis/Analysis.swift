/// Class/method/field resolution, reachability from the entry point,
/// basic blocks, and type dataflow with join checking. (Milestone 3.)
///
/// The parser (`ClassFile`) validates structure; this module answers what
/// the code means: which methods can run, where control flow joins, and
/// what type each slot holds there. Anything it cannot model precisely
/// throws `UnsupportedDiagnostic` naming class, method, descriptor, and
/// bytecode offset.
public enum Analysis {}
