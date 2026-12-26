import Analysis
import ClassFile

private let symbols = "java/text/DecimalFormatSymbols"
private let numberFormat = "java/text/NumberFormat"
private let numberProvider = "sun/util/locale/provider/NumberFormatProviderImpl"
private let symbolsProvider = "sun/util/locale/provider/DecimalFormatSymbolsProviderImpl"
private let localeProvider = "sun/util/locale/provider/LocaleProviderAdapter"
private let localeResources = "sun/util/locale/provider/LocaleResources"

/// The classes of `java.text` that format numbers ask an adapter for the
/// data of a locale, which the runtime has. The locale stands in for its
/// resources; `madeObject` makes the providers.
func numberFormatCallerFunction(caller: String, owner: String, name: String) -> String? {
    guard [symbols, numberFormat, numberProvider, "java/util/Scanner"].contains(caller) else { return nil }
    switch (owner, name) {
    case (localeProvider, "getAdapter"): return "spacebound_no_adapter"
    case (localeProvider, "forJRE"), (localeProvider, "getResourceBundleBased"): return "spacebound_no_jre_adapter"
    case (localeProvider, "forType"): return "spacebound_no_adapter_type"
    case (localeProvider, "getLocaleResources"): return "spacebound_locale_resources"
    case (localeResources, "getDecimalFormatSymbolsData"): return "spacebound_number_symbols"
    case (localeResources, "getNumberPatterns"): return "spacebound_number_patterns"
    default: return nil
    }
}

/// Dates in a `MessageFormat`, short forms such as `12K`, and the names and
/// lists that need a provider of every locale.
func isUnimplementedNumberFormatClass(caller: String, name: String) -> Bool {
    switch caller {
    case "java/text/MessageFormat": return ["java/text/DateFormat", "java/text/SimpleDateFormat"].contains(name)
    case numberProvider, symbolsProvider: return ["java/text/CompactNumberFormat", localeProvider, localeResources].contains(name)
    case symbols, numberFormat:
        return [localeProvider, localeResources, "sun/util/locale/provider/LocaleServiceProviderPool"].contains(name)
    default: return false
    }
}

/// Its receiver is passed as the code of the currency.
func isCurrencySymbol(owner: String, name: String, descriptor: String) -> Bool {
    (owner, name, descriptor) == ("java/util/Currency", "getSymbol", "(Ljava/util/Locale;)Ljava/lang/String;")
}
