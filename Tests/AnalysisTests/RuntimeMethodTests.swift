import Testing

@testable import Analysis

@Suite("Added methods of runtime classes")
struct RuntimeMethodTests {
    private func added(
        caller: String = "Main", _ owner: String, _ name: String, _ descriptor: String, isStatic: Bool = false
    ) -> MethodRef? {
        addedMethod(caller: caller, owner: owner, name: name, descriptor: descriptor, isStatic: isStatic)
    }

    @Test("The object is the first argument")
    func receiver() {
        #expect(added("java/lang/String", "lines", "()Ljava/util/stream/Stream;") == MethodRef(
            className: "java/lang/StringMethods", name: "lines",
            descriptor: "(Ljava/lang/String;)Ljava/util/stream/Stream;"))
        #expect(added("java/lang/Double", "max", "(DD)D", isStatic: true)?.descriptor == "(DD)D")
        // Builders share the methods of any text.
        #expect(added("java/lang/StringBuilder", "isEmpty", "()Z") == MethodRef(
            className: "java/lang/CharSequenceMethods", name: "isEmpty", descriptor: "(Ljava/lang/CharSequence;)Z"))
    }

    @Test("Other classes, constructors and the class itself have none")
    func none() {
        #expect(added("java/util/ArrayList", "size", "()I") == nil)
        #expect(added("java/lang/Integer", "<init>", "(I)V") == nil)
        let result = "java/util/regex/MatchResult"
        #expect(added(result, "start", "()I") != nil)
        #expect(added(caller: result + "Methods", result, "start", "()I") == nil)
    }

    @Test("A method of the JDK's own class can be replaced")
    func replaced() {
        let owner = "java/time/chrono/HijrahChronology"
        #expect(isReplacedMethod(owner: owner, name: "readConfigProperties"))
        #expect(added(owner, "readConfigProperties", "()V", isStatic: true)?.className == owner + "Methods")
        #expect(added(owner, "getId", "()Ljava/lang/String;") == nil)
        #expect(addedMethodOwner(owner + "Methods") == owner)
    }

    @Test("Only the formats of numbers and calendars go without an adapter")
    func adapters() {
        let adapter = "sun/util/locale/provider/LocaleProviderAdapter"
        #expect(isLocaleAdapterCall(caller: "java/text/DecimalFormat", owner: adapter))
        #expect(!isLocaleAdapterCall(caller: "java/text/DateFormat", owner: adapter))
        #expect(!isLocaleAdapterCall(caller: "java/text/DecimalFormat", owner: "java/util/Locale"))
    }

    @Test("A stack trace names the class that has the method in the JDK")
    func owner() {
        #expect(addedMethodOwner("java/lang/StringMethods") == "java/lang/String")
        #expect(addedMethodOwner("app/StringMethods") == nil)
    }

    @Test("The number of a thread needs no random numbers")
    func probe() {
        let random = "java/util/concurrent/ThreadLocalRandom"
        let adder = "java/util/concurrent/atomic/Striped64"
        #expect(isThreadProbe(caller: "java/util/concurrent/ConcurrentHashMap", owner: random, name: "getProbe"))
        #expect(isThreadProbe(caller: adder, owner: random, name: "current"))
        #expect(!isThreadProbe(caller: "Main", owner: random, name: "current"))
    }
}
