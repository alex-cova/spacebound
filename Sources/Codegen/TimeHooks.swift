import Analysis
import ClassFile

/// Files of the JDK that its classes read at run time. The image holds the
/// files that its classes need, because there may be no JDK where it runs.
public struct JDKDataFile: Sendable {
    /// The path in the module `java.base`, such as `lib/tzdb.dat`.
    public let path: String
    /// Classes that read the file. No other class can.
    public let readers: Set<String>

    var symbol: String { "spacebound_data_\(mangleComponent(path))" }
}

public let jdkDataFiles = [
    JDKDataFile(
        path: "lib/tzdb.dat", readers: ["sun/util/calendar/ZoneInfoFile$1", "java/time/zone/TzdbZoneRulesProvider"]),
    JDKDataFile(path: "classes/java/util/currency.data", readers: [currencyReader]),
    JDKDataFile(
        path: "classes/java/time/chrono/hijrah-config-Hijrah-umalqura_islamic-umalqura.properties",
        readers: ["java/time/chrono/HijrahChronologyMethods"]),
]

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

func timeFunction(owner: String, name: String) -> String? {
    switch (owner, name) {
    case ("java/util/TimeZone", "getSystemTimeZoneID"): return "spacebound_zone_system_id"
    case ("java/util/TimeZone", "getSystemGMTOffsetID"): return "spacebound_zone_offset_id"
    case ("sun/util/resources/LocaleTexts", "unsupported"): return "spacebound_no_locale_texts"
    case ("sun/util/locale/provider/LocaleServiceProviderPool", "available"): return "spacebound_available_locales"
    case ("sun/util/locale/provider/CalendarDataUtility", "retrieveFirstDayOfWeek"):
        return "spacebound_week_first_day"
    case ("sun/util/locale/provider/CalendarDataUtility", "retrieveMinimalDaysInFirstWeek"):
        return "spacebound_week_minimal_days"
    case ("sun/util/locale/provider/CalendarDataUtility", "findRegionOverride"): return "spacebound_locale_region"
    case ("jdk/internal/misc/VM", "getNanoTimeAdjustment"): return "spacebound_time_since"
    case ("java/util/zip/CRC32", "updateBytes0"): return "spacebound_crc32_bytes"
    case ("java/util/zip/CRC32", "updateByteBuffer0"): return "spacebound_crc32_memory"
    default: return nil
    }
}

/// Parts of the date classes that need the calendars of Thailand and Japan.
func isUnimplementedTimeClass(caller: String, name: String) -> Bool {
    switch caller {
    case "\(zoneProviders)$1": return name == "java/lang/ClassLoader"
    case "java/util/TimeZone": return ["java/lang/SecurityManager", "java/util/PropertyPermission"].contains(name)
    case "java/util/Calendar":
        return [
            "sun/util/spi/CalendarProvider", "sun/util/BuddhistCalendar", "java/util/JapaneseImperialCalendar",
        ].contains(name)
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
    // Changes to the table of currencies, in a file or a property.
    case ("java/util/Currency", "getValidCurrencyData"), ("java/util/Currency$CurrencyProperty", "info"): return true
    // Finds classes and files by the name of a locale. The names of dates have
    // a bundle that needs neither.
    case ("java/util/ResourceBundle", "getBundle"), ("java/util/ResourceBundle", "clearCache"): return true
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
    mutating func emitJDKDataFile(offset: Int) throws {
        guard let file = jdkDataFiles.first(where: { $0.readers.contains(classFile.thisClass) }) else { return }
        guard let bytes = context.jdkData[file.path] else {
            throw UnsupportedDiagnostic(
                context: methodContext, offset: offset, message: "the JDK has no file \(file.path)")
        }
        // Two classes may read the file, and the linker keeps one copy.
        fieldGlobals[file.symbol] =
            "@\(file.symbol) = linkonce_odr constant [\(bytes.count) x i8] c\"\(llvmEscape(bytes))\""
        let (label, length) = stringConstant(file.path, prefix: ".jdk")
        declares.insert("declare void @spacebound_jdk_file(ptr, ptr, i64)")
        emit(
            "  call void @spacebound_jdk_file(ptr \(constPtr(label, length)), ptr @\(file.symbol), i64 \(bytes.count))")
    }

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
        try emitJDKDataFile(offset: offset)
        syncLine(at: offset)
        if let check = made.check {
            declares.insert("declare void @\(check)(ptr)")
            var checked = popped[0]
            if !made.checkedFields.isEmpty { checked = popped[popped.count - 1] }
            for (owner, field) in made.checkedFields {
                let address = try fieldAddress(field, of: owner, in: checked, offset: offset)
                checked = fresh("%mf")
                emit("  \(checked) = load ptr, ptr \(address)")
            }
            emit("  call void @\(check)(ptr \(checked))")
            emitPendingCheck(at: offset)
        }
        var arguments: [String] = []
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
