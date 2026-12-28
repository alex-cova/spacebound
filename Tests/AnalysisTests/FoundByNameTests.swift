import Testing

@testable import Analysis

@Suite("What the JDK finds by name")
struct FoundByNameTests {
    @Test("A charset's name can be in these arguments")
    func charsetNames() {
        #expect(takesCharsetName(
            owner: "java/nio/charset/Charset", name: "forName", descriptor: "(Ljava/lang/String;)Ljava/nio/charset/Charset;"))
        #expect(takesCharsetName(owner: "java/lang/String", name: "getBytes", descriptor: "(Ljava/lang/String;)[B"))
        #expect(takesCharsetName(owner: "java/lang/String", name: "<init>", descriptor: "([BIILjava/lang/String;)V"))
        #expect(takesCharsetName(
            owner: "java/io/InputStreamReader", name: "<init>", descriptor: "(Ljava/io/InputStream;Ljava/lang/String;)V"))
    }

    @Test("Other texts name no charset")
    func otherTexts() {
        #expect(!takesCharsetName(owner: "java/lang/String", name: "getBytes", descriptor: "()[B"))
        #expect(!takesCharsetName(owner: "java/lang/String", name: "<init>", descriptor: "(Ljava/lang/String;)V"))
        // The name of a file.
        #expect(!takesCharsetName(owner: "java/io/PrintWriter", name: "<init>", descriptor: "(Ljava/lang/String;)V"))
        #expect(!takesCharsetName(owner: "java/util/Scanner", name: "<init>", descriptor: "(Ljava/lang/String;)V"))
        #expect(!takesCharsetName(
            owner: "java/io/InputStreamReader", name: "<init>",
            descriptor: "(Ljava/io/InputStream;Ljava/nio/charset/Charset;)V"))
    }

    @Test("The service loader leaves modules to the runtime")
    func services() {
        #expect(isReplacedMethod(owner: serviceLoader, name: "inExplicitModule"))
        #expect(!isReplacedMethod(owner: serviceLoader, name: "load"))
        #expect(madeObject(caller: moduleProviderIterator, owner: moduleProviderIterator, name: "iteratorFor")?.method
            == MethodRef(
                className: "java/util/ServiceLoaderMethods", name: "providers",
                descriptor: "(Ljava/lang/Class;Ljava/lang/ClassLoader;)Ljava/util/Iterator;"))
    }
}
