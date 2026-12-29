import Testing

@testable import Codegen

@Suite("JDK methods that are one runtime call")
struct RuntimeHookTests {
    @Test("Both ways to format a string are hooked, for String only")
    func stringFormat() {
        #expect(isStringFormat(owner: "java/lang/String", name: "format"))
        #expect(isStringFormat(owner: "java/lang/String", name: "formatted"))
        #expect(!isStringFormat(owner: "app/Report", name: "format"))
    }

    @Test("The formatter prints dates and numbers, and only its symbols of a locale are left out")
    func formatter() {
        let owner = formatSpecifierOwner
        func leftOut(_ name: String, _ descriptor: String) -> Bool {
            isUnimplementedCall(caller: owner, owner: owner, name: name, descriptor: descriptor)
        }
        #expect(leftOut("getDecimalFormatSymbols", "(Ljava/util/Locale;)Ljava/text/DecimalFormatSymbols;"))
        #expect(!leftOut("printDateTime", "(Ljava/util/Formatter;Ljava/lang/Object;Ljava/util/Locale;)V"))
        #expect(!leftOut("print", "(Ljava/util/Formatter;Ljava/math/BigDecimal;Ljava/util/Locale;)V"))
        #expect(!leftOut("print", "(Ljava/util/Formatter;DLjava/util/Locale;)V"))
        #expect(isUnimplementedClass(caller: owner, name: "java/text/DecimalFormat"))
        #expect(!isUnimplementedClass(caller: owner, name: "java/text/DateFormatSymbols"))
        #expect(!isUnimplementedClass(caller: "app/Report", name: "java/text/DecimalFormat"))
    }

    @Test("Reflection and atomic hooks do not claim program classes")
    func owners() {
        let name = "()Ljava/lang/String;"
        #expect(reflectionFunction(owner: "java/lang/reflect/Executable", name: "getName", descriptor: name)
            == "spacebound_member_name")
        #expect(reflectionFunction(owner: "java/lang/reflect/Parameter", name: "getName", descriptor: name)
            == "spacebound_parameter_name")
        #expect(reflectionFunction(owner: "app/Member", name: "getName", descriptor: name) == nil)
        #expect(atomicFunction(owner: "app/Counter", name: "set", descriptor: "(I)V") == nil)
    }

    @Test("A hook declares its function unless every module does")
    func declarations() {
        #expect(isDeclaredInEveryModule("spacebound_member_name"))
        #expect(isDeclaredInEveryModule("spacebound_atomic_int_get"))
        #expect(!isDeclaredInEveryModule("spacebound_member"))
        #expect(!isDeclaredInEveryModule("spacebound_parameter_name"))
    }

    @Test("SharedSecrets stream and writer accessors are null hooks")
    func sharedSecretsAccessors() {
        let owner = "jdk/internal/access/SharedSecrets"
        #expect(fixedAnswer(owner: owner, name: "getJavaIOPrintStreamAccess") == 0)
        #expect(fixedAnswer(owner: owner, name: "getJavaIOPrintWriterAccess") == 0)
        #expect(isAccessRegistration(owner: owner, name: "setJavaIOCPrintWriterAccess"))
        #expect(isAccessRegistration(owner: owner, name: "setJavaIOCPrintStreamAccess"))
    }

    @Test("File natives follow the JDK build: access0 that returns or throws, and exists0")
    func fileNativesOfJDKBuilds() {
        let owner = "sun/nio/fs/UnixNativeDispatcher"
        // Corretto 21 and JDK 27 return the errno; Oracle's 21.0.11 throws.
        #expect(fileSystemFunction(owner: owner, name: "access0", descriptor: "(JI)I") == "spacebound_nio_access")
        #expect(!throwsUnixException(owner: owner, name: "access0", descriptor: "(JI)I"))
        #expect(fileSystemFunction(owner: owner, name: "access0", descriptor: "(JI)V") == "spacebound_nio_check_access")
        #expect(throwsUnixException(owner: owner, name: "access0", descriptor: "(JI)V"))
        // Oracle's 21.0.11 also asks whether a path exists, without an exception.
        #expect(fileSystemFunction(owner: owner, name: "exists0", descriptor: "(J)Z") == "spacebound_nio_exists")
        #expect(!throwsUnixException(owner: owner, name: "exists0", descriptor: "(J)Z"))
        #expect(!throwsUnixException(owner: owner, name: "stat0", descriptor: "(JLsun/nio/fs/UnixFileAttributes;)I"))
        #expect(throwsUnixException(owner: owner, name: "lstat0", descriptor: "(JLsun/nio/fs/UnixFileAttributes;)V"))
    }
}
