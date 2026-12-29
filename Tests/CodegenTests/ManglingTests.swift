import Testing

@testable import Codegen

@Suite("Mangling")
struct ManglingTests {
    @Test("Main entry mangles as documented")
    func mainEntry() {
        #expect(mangleMethod(
            className: "Ops", name: "main", descriptor: "([Ljava/lang/String;)V")
            == "sb_Ops_main__p_aLjava_slang_sString_e_qV")
    }

    @Test("Escape keeps distinct names distinct")
    func injective() {
        #expect(mangleComponent("a/b.C") != mangleComponent("a_b.C"))
        #expect(mangleComponent("A$B") != mangleComponent("A_B"))
        #expect(mangleComponent("<init>") != mangleComponent("init"))
        #expect(mangleComponent("<clinit>") != mangleComponent("clinit"))
        #expect(mangleComponent("[I") != mangleComponent("I"))
        #expect(mangleComponent("()V") != mangleComponent(")V("))
    }

    @Test("Field, guard, and done-flag names")
    func relatedSymbols() {
        #expect(mangleField(className: "Calc", name: "base", descriptor: "I")
            == "sb_Calc_fld_base_I")
        #expect(mangleGuard(className: "Calc") == "sb_Calc_clinit_guard")
        #expect(mangleClinitDone(className: "Calc") == "sb_Calc_clinit_done")
    }

    @Test("Slashes and dollars survive readably")
    func readable() {
        #expect(mangleComponent("com/foo/Bar$Baz") == "com_sfoo_sBar_dBaz")
    }

    @Test("Long components hash to bounded, distinct symbols")
    func longComponents() {
        let a = String(repeating: "a", count: 60_000) + "/One"
        let b = String(repeating: "a", count: 60_000) + "/Two"
        let ma = mangleComponent(a)
        let mb = mangleComponent(b)
        #expect(ma.count < 80)
        #expect(mb.count < 80)
        #expect(ma != mb)
        #expect(ma.hasPrefix("_H"))
        #expect(ma == mangleComponent(a))
        #expect(mangleMethod(className: a, name: "run", descriptor: "()V")
            == "sb_\(ma)_run__p_qV")
    }
}
