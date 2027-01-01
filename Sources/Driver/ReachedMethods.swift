import Analysis
import ClassFile
import Codegen

/// A reachable method that the build may have to compile, with what each step
/// asks about it, found once.
struct ReachedMethod: Sendable {
    let ref: MethodRef
    /// The place of its declaration in `methods` of its class, or nil if the
    /// class is not loaded or does not declare it.
    let place: Int?
    /// Whether code generation handles calls of it itself.
    let isIntrinsic: Bool
}

private struct Signature: Hashable {
    let name: String
    let descriptor: String
}

/// `methods`, which are sorted by `methodRefLess`, without those that `skips`
/// names. The order stays, so the methods of a class are next to each other.
func reachedMethods(
    _ methods: [MethodRef], classes: [String: ClassFile], skips: (MethodRef) -> Bool,
    hasJDKVersion: (String) -> Bool
) -> [ReachedMethod] {
    var reached: [ReachedMethod] = []
    reached.reserveCapacity(methods.count)
    var current: String?
    var declared: [MethodInfo] = []
    var places: [Signature: Int] = [:]
    var isLoaded = false
    for ref in methods {
        if skips(ref) { continue }
        if ref.className != current {
            current = ref.className
            declared = classes[ref.className]?.methods ?? []
            places.removeAll(keepingCapacity: true)
            for (place, method) in declared.enumerated() {
                let signature = Signature(name: method.name, descriptor: method.descriptor)
                // As `first(where:)` would find it.
                if places[signature] == nil { places[signature] = place }
            }
            isLoaded = hasJDKVersion(ref.className)
        }
        let place = places[Signature(name: ref.name, descriptor: ref.descriptor)]
        let isStatic = place.map { declared[$0].accessFlags & 0x0008 != 0 }
            ?? reachableMethodIsStatic(ref, classes: classes)
        reached.append(ReachedMethod(
            ref: ref, place: place,
            isIntrinsic: isIntrinsic(
                owner: ref.className, name: ref.name, descriptor: ref.descriptor, isStatic: isStatic,
                isLoaded: isLoaded)))
    }
    return reached
}
