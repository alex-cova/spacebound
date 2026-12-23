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
}