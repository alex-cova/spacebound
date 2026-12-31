import Analysis
import ClassFile

/// Files of the JDK that its classes read at run time. The image holds the
/// files that its classes need, because there may be no JDK where it runs.
public struct JDKDataFile: Sendable {
    /// The path in its module, such as `lib/tzdb.dat`. A `*` stands for the
    /// name of one directory, which has the version of the data in it.
    public let path: String
    public var module = "java.base"
    /// Whether the build makes it; see `packageVersions`.
    public var isMade = false
    /// Classes that read the file. No other class can.
    public let readers: Set<String>

    public func matches(_ other: String) -> Bool {
        let parts = path.split(separator: "/"), others = other.split(separator: "/")
        return parts.count == others.count && zip(parts, others).allSatisfy { $0 == "*" || $0 == $1 }
    }
}

public let jdkDataFiles = [
    JDKDataFile(
        path: "lib/tzdb.dat",
        // Without the security manager, from JDK 24 on, a class does itself
        // what one of its anonymous classes did for it.
        readers: ["sun/util/calendar/ZoneInfoFile$1", "sun/util/calendar/ZoneInfoFile",
            "java/time/zone/TzdbZoneRulesProvider"]),
    JDKDataFile(path: "classes/java/util/currency.data", readers: [currencyReader, "java/util/Currency"]),
    JDKDataFile(
        path: "classes/java/time/chrono/hijrah-config-Hijrah-umalqura_islamic-umalqura.properties",
        readers: ["java/time/chrono/HijrahChronologyMethods"]),
    JDKDataFile(path: "classes/java/lang/uniName.dat", readers: ["java/lang/CharacterName"]),
    JDKDataFile(path: "\(icuData)/ubidi.icu", readers: ["jdk/internal/icu/impl/UBiDiProps"]),
    JDKDataFile(path: "\(icuData)/uprops.icu", readers: ["jdk/internal/icu/impl/UCharacterProperty"]),
    JDKDataFile(path: "\(icuData)/nfc.nrm", readers: ["jdk/internal/icu/impl/Norm2AllModes$NFCSingleton"]),
    JDKDataFile(path: "\(icuData)/nfkc.nrm", readers: ["jdk/internal/icu/impl/Norm2AllModes$NFKCSingleton"]),
    JDKDataFile(path: "classes/sun/net/idn/uidna.spp", readers: ["java/net/IDN", "java/net/IDN$1"]),
    JDKDataFile(path: "conf/security/java.security", readers: ["java/security/Security"]),
    JDKDataFile(path: "lib/security/cacerts", readers: ["sun/security/ssl/TrustStoreManager"]),
    JDKDataFile(path: "conf/net.properties", readers: ["sun/net/NetProperties"]),
    JDKDataFile(path: packageVersionsFile, isMade: true, readers: ["java/lang/Packages"]),
    JDKDataFile(path: "conf/logging.properties", module: "java.logging", readers: ["java/util/logging/LogManager"]),
]

public let packageVersionsFile = "packages"
private let icuData = "classes/jdk/internal/icu/impl/data/*"
private let currencyReader = "java/util/Currency$1"
private let zoneProviders = "java/time/zone/ZoneRulesProvider"
private let staticProperty = "jdk/internal/util/StaticProperty"
private let localeProvider = "sun/util/locale/provider/LocaleProviderAdapter"

/// `callerFunction` for dates, time zones and currencies.
func timeCallerFunction(caller: String, owner: String, name: String) -> String? {
    switch (caller, owner, name) {
    // The files below this directory are the ones in the image.
    case (_, staticProperty, "javaHome") where jdkDataFiles.contains(where: { $0.readers.contains(caller) }):
        return "spacebound_jdk_home"
    // Native code gets the directory and ignores it.
    case ("java/util/TimeZone", staticProperty, "javaHome"): return "spacebound_jdk_home"
    case ("java/util/TimeZone", "java/util/Properties", "getProperty"),
        (currencyReader, "java/util/Properties", "getProperty"):
        return "spacebound_property_of"
    case ("java/util/TimeZone", "java/util/Properties", "setProperty"): return "spacebound_property_of_set"
    // No provider, so that the locale decides.
    case ("java/util/Calendar", localeProvider, "getAdapter"): return "spacebound_no_adapter"
    case ("java/util/Calendar", localeProvider, "getCalendarProvider"): return "spacebound_no_calendar_provider"
    // `Class.newInstance` makes the object; see `madeObject`.
    case ("sun/util/calendar/CalendarSystem", "java/lang/Class", "forName"): return "spacebound_no_class"
    // A provider class that a property names.
    case ("\(zoneProviders)$1", "java/lang/Class", "newInstance"): return "spacebound_zone_provider"
    // No further providers of zones; see `madeObject`.
    case (zoneProviders, "java/lang/ClassLoader", "getSystemClassLoader"): return "spacebound_no_loader"
    case (zoneProviders, "java/util/ServiceLoader", "load"): return "spacebound_no_service_loader"
    case ("java/util/UUID", "java/security/MessageDigest", "getInstance"): return "spacebound_no_digest"
    case ("java/util/UUID", "java/security/MessageDigest", "digest"): return "spacebound_md5"
    default: return nil
    }
}

/// The texts of a language. Each kind has a function of its own, so that a
/// program has only the kinds that it can ask for.
private func languageFunction(_ name: String) -> String? {
    for (prefix, kind) in ["date": "dates", "zone": "zones", "name": "names", "currency": "currencies"] {
        if name == "\(prefix)Parts" { return "spacebound_language_\(kind)_parts" }
        if name == "\(prefix)Texts" { return "spacebound_language_\(kind)_texts" }
    }
    return nil
}

func timeFunction(owner: String, name: String) -> String? {
    switch (owner, name) {
    case ("java/util/TimeZone", "getSystemTimeZoneID"): return "spacebound_zone_system_id"
    case ("java/util/TimeZone", "getSystemGMTOffsetID"): return "spacebound_zone_offset_id"
    case ("sun/util/resources/LocaleTexts", _): return languageFunction(name)
    case ("sun/util/locale/provider/LocaleServiceProviderPool", "availableNames"): return "spacebound_available_locales"
    case ("sun/util/locale/provider/CalendarDataUtility", "retrieveFirstDayOfWeek"):
        return "spacebound_week_first_day"
    case ("sun/util/locale/provider/CalendarDataUtility", "retrieveMinimalDaysInFirstWeek"):
        return "spacebound_week_minimal_days"
    case ("jdk/internal/misc/VM", "getNanoTimeAdjustment"): return "spacebound_time_since"
    case ("java/util/zip/CRC32", "updateBytes0"): return "spacebound_crc32_bytes"
    case ("java/util/zip/CRC32", "updateByteBuffer0"): return "spacebound_crc32_memory"
    default: return nil
    }
}

/// Parts of the date classes that a program does not have.
func isUnimplementedTimeClass(caller: String, name: String) -> Bool {
    switch caller {
    case "\(zoneProviders)$1": return name == "java/lang/ClassLoader"
    case "java/util/TimeZone": return ["java/lang/SecurityManager", "java/util/PropertyPermission"].contains(name)
    case "java/util/Calendar":
        return name == "sun/util/spi/CalendarProvider"
    default: return false
    }
}

/// `Calendar` names the class of the provider that it asks for, and
/// `timeCallerFunction` ignores it.
func isUnusedLiteral(caller: String, name: String) -> Bool {
    caller == "java/util/Calendar" && name == "sun/util/spi/CalendarProvider"
}

func isUnimplementedTimeCall(owner: String, name: String) -> Bool {
    switch (owner, name) {
    default: return false
    }
}

/// `AccessController.doPrivileged(action)` without a security manager is
/// `action.run()`: the interface of the action. The JDK wraps what an action of
/// the second kind throws, and these classes only unwrap it.
func privilegedAction(caller: String, owner: String, name: String, descriptor: String) -> String? {
    guard owner == "java/security/AccessController", name == "doPrivileged" else { return nil }
    switch descriptor {
    case "(Ljava/security/PrivilegedAction;)Ljava/lang/Object;": return "java/security/PrivilegedAction"
    case "(L\(privilegedExceptionAction);)Ljava/lang/Object;" where runsPrivilegedActions(caller):
        return privilegedExceptionAction
    default: return nil
    }
}

extension MethodEmitter {
    /// Tells the runtime about the file that this class is about to read.
    /// See `madeObject`.
    mutating func emitMadeObject(
        _ made: MadeObject, parsed: ParsedMethodDescriptor, isStatic: Bool, depth: inout Int, offset: Int
    ) throws {
        var popped: [String] = []
        for _ in parsed.parameters { popped.append(try popRefSlot(depth: &depth)) }
        if !isStatic {
            popped.append(
                made.describesReceiver
                    ? try popReceiverNonNull(depth: &depth, offset: offset) : try popRefSlot(depth: &depth))
        }
        if let check = made.check {
            declares.insert("declare void @\(check)(ptr)")
            emit("  call void @\(check)(ptr \(popped[0]))")
            emitPendingCheck(at: offset)
        }
        var arguments: [String] = []
        if !made.firstFields.isEmpty {
            var first = popped[popped.count - 1]
            for (owner, field) in made.firstFields {
                let address = try fieldAddress(field, of: owner, in: first, offset: offset)
                first = fresh("%mf")
                emit("  \(first) = load ptr, ptr \(address)")
            }
            arguments = ["ptr \(first)", "ptr \(popped[0])"]
        }
        if let argument = made.argument {
            let receiver = made.describesReceiver ? popped.last : nil
            declares.insert("declare ptr @\(argument)(\(receiver == nil ? "" : "ptr"))")
            let value = fresh("%mo")
            emit("  \(value) = call ptr @\(argument)(\(receiver.map { "ptr \($0)" } ?? ""))")
            arguments.append("ptr \(value)")
        }
        let parameters = try parseMethodDescriptor(made.method.descriptor).parameters.count
        if let passed = made.passed {
            arguments = passed.map { $0 ?? "ptr \(popped[0])" }
        }
        arguments += Array(repeating: "ptr null", count: parameters - arguments.count)
        let object = made.method.name == "<init>"
            ? try emitJavaNew(made.method, arguments, offset: offset)
            : try emitJavaCall(made.method, isStatic: true, arguments, offset: offset)
        pushPtr(object, depth: &depth)
        emitPendingCheck(at: offset)
    }
}

extension ModuleGen {
    /// The files of the JDK that this class reads.
    private var jdkFiles: [(path: String, bytes: [UInt8], symbol: String)] {
        let files = jdkDataFiles.filter { $0.readers.contains(classFile.thisClass) }
        guard !files.isEmpty else { return [] }
        return context.jdkData.sorted(by: { $0.key < $1.key }).compactMap { path, bytes in
            guard files.contains(where: { $0.matches(path) }) else { return nil }
            return (path, bytes, "spacebound_data_\(mangleComponent(path))")
        }
    }

    mutating func emitJDKDataFiles() {
        for (path, bytes, symbol) in jdkFiles {
            let (label, length) = stringConstant(path, prefix: ".jdk")
            emit("  call void @spacebound_jdk_file(ptr \(constPtr(label, length)), ptr @\(symbol), i64 \(bytes.count))")
        }
    }

    /// The contents behind `emitJDKDataFiles`. Two classes may read the same
    /// file, and the linker keeps one copy.
    mutating func declareJDKDataFiles(fieldGlobals: inout [String: String]) {
        let files = jdkFiles
        guard !files.isEmpty else { return }
        declares.insert("declare void @spacebound_jdk_file(ptr, ptr, i64)")
        for (_, bytes, symbol) in files {
            fieldGlobals[symbol] = "@\(symbol) = linkonce_odr constant [\(bytes.count) x i8] c\"\(llvmEscape(bytes))\""
        }
    }
}
