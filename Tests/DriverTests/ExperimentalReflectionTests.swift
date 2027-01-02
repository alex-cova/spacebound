import Testing

@testable import Driver

@Suite struct ExperimentalReflectionTests {
    @Test func onlyInferredAndFullAreExperimental() {
        for mode in [ReflectionMode.minimal, .app] {
            #expect(!mode.isExperimental && mode.experimentalWarning == nil)
        }
        for mode in [ReflectionMode.inferred, .full] {
            #expect(mode.isExperimental)
            #expect(mode.experimentalWarning?.contains("--reflection=\(mode.rawValue) is experimental") == true)
        }
    }

    @Test func fullRefusesToLeaveClassesOfAJarOut() throws {
        try requireAllClasses(indexed: ["a/App", "module-info", "a/package-info"]) { $0 == "a/App" }
        #expect {
            try requireAllClasses(indexed: ["a/App", "a/Unused"]) { $0 == "a/App" }
        } throws: { "\($0)".contains("a.Unused") }
    }
}
