import Testing
@testable import Analysis

@Test func signaturesNameTheirClasses() {
    #expect(classesInSignature("Ljava/util/List<+Lshop/Item;>;") == ["shop/Item", "java/util/List"])
    #expect(
        classesInSignature("<T:Ljava/lang/Object;U::Lshop/Priced<TT;>;>(TT;[Lshop/Outer<TU;>.Inner<*>;IJ)V^Lshop/Full;")
            == ["java/lang/Object", "shop/Priced", "shop/Outer", "shop/Outer$Inner", "shop/Full"])
    #expect(classesInSignature("Lshop/Outer$Nested;") == ["shop/Outer$Nested"])
    #expect(classesInSignature("TT;").isEmpty)
    #expect(classesInSignature("Lbroken<").count == 1)
}
