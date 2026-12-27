import ClassFile
import Foundation
import Testing

@testable import Driver

@Suite("Spring resources")
struct SpringResourcesTests {
    private func directory(_ files: [String: String]) throws -> String {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-spring-resources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (name, text) in files {
            let file = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        return root.path
    }

    @Test("Nested factory class names use the binary name from the index")
    func nestedFactoryNames() throws {
        let root = try directory([
            "META-INF/spring.factories": "shop.Service=shop.Outer.Inner\n",
        ])
        let location = ClassLocation(
            displayName: "test.jar!shop/Outer$Inner.class", jarPath: "test.jar",
            entryPath: "shop/Outer$Inner.class")
        let catalog = LazyClassCatalog(index: ClassIndex(locations: ["shop/Outer$Inner": location]))
        let resources = loadSpringResources([root], catalog: catalog)
        #expect(resources.factories["shop/Service"] == ["shop/Outer$Inner"])
    }

    @Test("Reads factories, imports and auto-configuration conditions")
    func readsResources() throws {
        let root = try directory([
            "META-INF/spring.factories": """
                # factories
                shop.Service=\\
                  shop.First, \\
                  shop.Second
                shop.Other=shop.Third
                """,
            "META-INF/spring/org.springframework.boot.autoconfigure.AutoConfiguration.imports": """
                # candidates
                shop.ActiveAutoConfiguration
                shop.MissingAutoConfiguration
                shop.ReactiveAutoConfiguration
                """,
            "META-INF/spring-autoconfigure-metadata.properties": """
                shop.MissingAutoConfiguration.ConditionalOnClass=not.present.Library
                shop.ReactiveAutoConfiguration.ConditionalOnWebApplication=REACTIVE
                """,
        ])
        let resources = loadSpringResources([root], catalog: nil)
        #expect(resources.factories["shop/Service"] == ["shop/First", "shop/Second"])
        #expect(resources.factories["shop/Other"] == ["shop/Third"])
        let imports = resources.imports["org.springframework.boot.autoconfigure.AutoConfiguration"]
        #expect(imports == [
            "shop/ActiveAutoConfiguration", "shop/MissingAutoConfiguration", "shop/ReactiveAutoConfiguration",
        ])
        let hasClass: (String) -> Bool = { ["shop/ActiveAutoConfiguration", "shop/MissingAutoConfiguration",
            "shop/ReactiveAutoConfiguration", "shop/First", "shop/Second"].contains($0) }
        #expect(springBootConfigurationIsPossible(
            "shop/ActiveAutoConfiguration", resources: resources, hasClass: hasClass,
            hasServlet: true, hasReactive: false))
        #expect(!springBootConfigurationIsPossible(
            "shop/MissingAutoConfiguration", resources: resources, hasClass: hasClass,
            hasServlet: true, hasReactive: false))
        #expect(!springBootConfigurationIsPossible(
            "shop/ReactiveAutoConfiguration", resources: resources, hasClass: hasClass,
            hasServlet: true, hasReactive: false))
    }
}
