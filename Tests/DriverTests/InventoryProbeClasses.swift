import SpaceboundTestSupport
import Foundation

enum InventoryProbeClasses {
    /// Two default-package classes with sun.* `ldc` probes (not compilable with `javac --release`).
    static func write(to directory: URL) throws {
        let bAsm = Asm()
        var touchB: [UInt8] = ldcClassLiteral(bAsm, "sun/util/calendar/BaseCalendar")
        touchB += [0xB1]
        let invSunB = bAsm.buildData(
            thisClass: "InvSunB", access: 0x0020,
            methods: [
                Asm.AsmMethod(
                    access: 0x000A, name: "touch", desc: "()V",
                    maxStack: 1, maxLocals: 0, code: touchB),
            ])

        let aAsm = Asm()
        let touchBRef = aAsm.methodref(owner: "InvSunB", name: "touch", desc: "()V")
        var mainCode: [UInt8] = [0xB8, UInt8(touchBRef >> 8), UInt8(touchBRef & 0xFF)]
        let touchARef = aAsm.methodref(owner: "InvSunA", name: "touchA", desc: "()V")
        mainCode += [0xB8, UInt8(touchARef >> 8), UInt8(touchARef & 0xFF), 0xB1]
        var touchA: [UInt8] = ldcClassLiteral(aAsm, "sun/util/spi/CalendarProvider")
        touchA += [0xB1]
        let invSunA = aAsm.buildData(
            thisClass: "InvSunA", access: 0x0021,
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                    maxStack: 1, maxLocals: 1, code: mainCode),
                Asm.AsmMethod(
                    access: 0x000A, name: "touchA", desc: "()V",
                    maxStack: 1, maxLocals: 0, code: touchA),
            ])

        try invSunA.write(to: directory.appendingPathComponent("InvSunA.class"))
        try invSunB.write(to: directory.appendingPathComponent("InvSunB.class"))
    }

    private static func ldcClassLiteral(_ asm: Asm, _ binaryName: String) -> [UInt8] {
        let idx = asm.klass(binaryName)
        if idx < 256 { return [0x12, UInt8(idx)] }
        return [0x13, UInt8(idx >> 8), UInt8(idx & 0xFF)]
    }

    /// A default-package `Sub` extending `java/util/Properties` whose `main`
    /// passes a `Sub` where `java/util/Map` is expected. `Map` is admitted
    /// from the JDK while the `Properties` middle stays home: exactly the
    /// Spring `ManagedProperties` → `Map` shape, without the 52M fat jar.
    static func writePropsSubclass(to directory: URL) throws {
        let asm = Asm()
        let superInit = asm.methodref(owner: "java/util/Properties", name: "<init>", desc: "()V")
        let ownInit = asm.methodref(owner: "Sub", name: "<init>", desc: "()V")
        let take = asm.methodref(owner: "Sub", name: "take", desc: "(Ljava/util/Map;)V")
        let subClass = asm.klass("Sub")
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
        let initCode: [UInt8] = [0x2A, 0xB7] + u16(superInit) + [0xB1]
        let takeCode: [UInt8] = [0xB1]
        var mainCode: [UInt8] = [0xBB]
        mainCode += u16(subClass)
        mainCode += [0x59, 0xB7]
        mainCode += u16(ownInit)
        mainCode += [0xB8]
        mainCode += u16(take)
        mainCode += [0xB1]
        let sub = asm.buildData(
            thisClass: "Sub", superClass: "java/util/Properties",
            methods: [
                Asm.AsmMethod(
                    access: 0x0001, name: "<init>", desc: "()V",
                    maxStack: 1, maxLocals: 1, code: initCode),
                Asm.AsmMethod(
                    access: 0x0009, name: "take", desc: "(Ljava/util/Map;)V",
                    maxStack: 0, maxLocals: 1, code: takeCode),
                Asm.AsmMethod(
                    access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                    maxStack: 2, maxLocals: 1, code: mainCode),
            ])
        try sub.write(to: directory.appendingPathComponent("Sub.class"))
    }
}