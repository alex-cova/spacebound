import Testing

@testable import Analysis

@Suite struct ExpressionNamesTests {
    private func names(_ expression: String) -> ExpressionNames {
        var names = ExpressionNames()
        names.add(expression: expression)
        return names
    }

    @Test func callsAndProperties() {
        let found = names("user.name.toUpperCase().contains('a.b(c)') and #event.count > 2")
        #expect(
            found.methods == [
                "getUser", "isUser", "getName", "isName", "toUpperCase", "contains", "getCount", "isCount",
            ])
        #expect(found.fields == ["user", "name", "count"])
        #expect(found.types.isEmpty)
    }

    @Test func classes() {
        let found = names("T(Math).PI + T( java.util.Map.Entry ).x() + new java.util.Date(0L).time + new int[2].length")
        #expect(found.types == ["java/lang/Math", "java/util/Map/Entry", "java/util/Date", "java/lang/int"])
        #expect(found.methods.contains("x"))
        #expect(!found.methods.contains("Date"))
    }

    @Test func variablesBeansAndOperators() {
        let found = names("@orders.size() ge #limit && name matches 'x' && a.matches('y') && not true")
        #expect(found.methods == ["size", "getName", "isName", "getA", "isA", "matches"])
    }

    @Test func templates() {
        var found = ExpressionNames()
        found.add(template: "plain.text() #{'}'.strip() + {1, 2}.size()} more.text() #{${count}.intValue()} #{open.end()")
        #expect(found.methods == ["strip", "size", "getCount", "isCount", "intValue", "end", "getOpen", "isOpen"])
    }

    @Test func whatLooksLikeAnExpression() {
        #expect(ExpressionNames.looksLikeExpression("#event.active"))
        #expect(ExpressionNames.looksLikeExpression("hasRole('X')"))
        #expect(!ExpressionNames.looksLikeExpression("A list (all of it)"))
        #expect(!ExpressionNames.looksLikeExpression("0 0 * * * #"))
    }
}
