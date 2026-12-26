import Testing

@testable import Driver

@Suite("JDK inventory")
struct InventoryTests {
    @Test("Groups blockers that one fix unlocks")
    func groupsRecurringBlockers() {
        #expect(
            inventoryBlockerGroup(
                "class literals need reflection (unsupported): java.lang.Integer")
                == "class literals need reflection (unsupported)")
        #expect(
            inventoryBlockerGroup(
                "only StringConcatFactory.makeConcatWithConstants is supported (no lambdas)")
                == "unsupported invokedynamic bootstrap")
        #expect(
            inventoryBlockerGroup("unsupported invokedynamic bootstrap")
                == "unsupported invokedynamic bootstrap")
        let unloaded = "cannot allocate array of unloaded class java.lang.Number"
        #expect(inventoryBlockerGroup(unloaded) == unloaded)
        let floats = "float/double arrive in milestone 5"
        #expect(inventoryBlockerGroup(floats) == floats)
        let recipe = "StringConcatFactory recipe must be a string constant"
        #expect(inventoryBlockerGroup(recipe) == recipe)
        #expect(
            inventoryBlockerGroup(
                "class literals need reflection (unsupported): sun.util.spi.CalendarProvider")
                == "class literals need reflection (unsupported)")
    }

    @Test("Tells how a default build gets a class")
    func admission() {
        #expect(inventoryAdmission("java/lang/Thread", hasRuntimeMethods: true) == .runtime)
        #expect(inventoryAdmission("java/util/ArrayList", hasRuntimeMethods: true) == .always)
        #expect(inventoryAdmission("java/util/stream/Stream", hasRuntimeMethods: false) == .onDemand)
        #expect(inventoryAdmission("no/such/Class", hasRuntimeMethods: false) == .notAdmitted)
        #expect(inventoryAdmission("no/such/Class", hasRuntimeMethods: true) == .runtime)
    }
}
