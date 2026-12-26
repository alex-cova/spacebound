import ClassFile
import Foundation
import Testing

@Suite struct JarManifestTests {
    @Test func attributesOfPackages() {
        let text = [
            "Manifest-Version: 1.0", "Implementation-Title: a very long title that goes on o", " n the next line", "Specification-Version: 2", "",
            "Name: shop/cart/", "Specification-Version: 3", "Sealed: true", "", "", "Name: shop/logo.png", "Type: image", "",
        ].joined(separator: "\r\n")
        let manifest = JarManifest(Data(text.utf8))
        #expect(manifest.main.count == 3)
        #expect(manifest.attribute("Implementation-Title", ofPackage: "shop/cart") == "a very long title that goes on on the next line")
        #expect(manifest.attribute("Specification-Version", ofPackage: "shop/cart") == "3")
        #expect(manifest.attribute("Specification-Version", ofPackage: "shop") == "2")
        #expect(manifest.attribute("Implementation-Vendor", ofPackage: "shop") == nil)
        #expect(manifest.entries["shop/logo.png"]?["Type"] == "image")
    }

    @Test func withoutAnEmptyLineAtTheEnd() {
        #expect(JarManifest(Data("Main-Class: shop.Main".utf8)).main == ["Main-Class": "shop.Main"])
    }
}
