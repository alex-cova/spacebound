import Foundation
import Testing

@Suite("Build inventory mode")
struct InventoryModeTests {
    @Test("fail-fast stops codegen before full inventory")
    func failFastCodegen() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let spacebound = repo.appendingPathComponent(".build/debug/spacebound")
        guard FileManager.default.fileExists(atPath: spacebound.path) else { return }

        let classDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-inv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: classDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: classDir) }

        try InventoryProbeClasses.write(to: classDir)

        let statsFull = classDir.appendingPathComponent("full-stats.json")
        let statsFast = classDir.appendingPathComponent("fast-stats.json")
        let outFull = classDir.appendingPathComponent("out-full")
        let outFast = classDir.appendingPathComponent("out-fast")

        func runSpacebound(inventory: String?, stats: URL, output: URL) throws -> Int32 {
            var args = [
                spacebound.path, "build", "--no-default-jdk", "-o", output.path,
                "--main-class", "InvSunA", "--stats-json", stats.path, classDir.path,
            ]
            if let inventory {
                args.insert(contentsOf: ["--inventory", inventory], at: 2)
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = args
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        }

        #expect(try runSpacebound(inventory: nil, stats: statsFull, output: outFull) == 1)
        #expect(try runSpacebound(inventory: "fail-fast", stats: statsFast, output: outFast) == 1)

        let full = try JSONSerialization.jsonObject(with: Data(contentsOf: statsFull)) as! [String: Any]
        let fast = try JSONSerialization.jsonObject(with: Data(contentsOf: statsFast)) as! [String: Any]
        let fullAttempts = full["codegen_modules_attempted"] as? Int ?? 0
        let fastAttempts = fast["codegen_modules_attempted"] as? Int ?? 0
        let fullDiags = full["diagnostics"] as? Int ?? 0
        let fastDiags = fast["diagnostics"] as? Int ?? 0

        #expect(fast["inventory"] as? String == "fail-fast")
        #expect(fast["codegen_stopped_early"] as? Bool == true)
        #expect(fastAttempts > 0)
        #expect(fastAttempts < fullAttempts)
        #expect(fastDiags > 0)
        #expect(fastDiags <= fullDiags)
    }
}