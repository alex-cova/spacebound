import ClassFile
import Testing

@testable import Analysis

@Suite("Reachability session lifetime")
struct ReachabilitySessionLifetimeTests {
    @Test("A started session is freed with its last owner, and the classes it loaded with it")
    func freed() {
        weak var remaining: ReachabilitySession?
        do {
            let session = ReachabilitySession(
                entries: [], classes: [:], includeObjectToString: false, skipBody: nil, deadInvokes: [],
                loadClass: nil, externalOwnerSites: false, keepsNamedConstructors: false,
                namedTextClasses: nil, sameArchive: nil, expressions: ExpressionNames(), hints: [],
                stopsAt: { _, _, _ in false }, hasRuntimeBody: { _ in false },
                findServiceProviders: { [:] }, findClasses: { _ in [] })
            // Makes the rules, which call back into the session.
            session.start()
            remaining = session
            #expect(remaining != nil)
        }
        #expect(remaining == nil)
    }
}
