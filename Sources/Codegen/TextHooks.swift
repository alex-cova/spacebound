import Analysis
import ClassFile

/// Runtime functions for `java.util.Locale`, which the runtime implements.
func textFunction(owner: String, name: String, descriptor: String, isStatic: Bool) -> String? {
    switch owner {
    case localeOwner: return localeFunction(name: name, descriptor: descriptor)
    default: return nil
    }
}

private let text = "Ljava/lang/String;"
private let locale = "Ljava/util/Locale;"

private func localeFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("<init>", "(\(text))V"): return "spacebound_locale_init1"
    case ("<init>", "(\(text)\(text))V"): return "spacebound_locale_init2"
    case ("<init>", "(\(text)\(text)\(text))V"): return "spacebound_locale_init3"
    case ("of", "(\(text))\(locale)"): return "spacebound_locale_of1"
    case ("of", "(\(text)\(text))\(locale)"): return "spacebound_locale_of2"
    case ("of", "(\(text)\(text)\(text))\(locale)"): return "spacebound_locale_of3"
    case ("equals", _): return "spacebound_locale_equals"
    case ("hashCode", _): return "spacebound_locale_hash"
    case ("forLanguageTag", _): return "spacebound_locale_for_language_tag"
    case ("toLanguageTag", _): return "spacebound_locale_to_language_tag"
    case ("getScript", _): return "spacebound_locale_get_script"
    case ("hasExtensions", _): return "spacebound_locale_has_extensions"
    case ("getUnicodeLocaleType", _): return "spacebound_locale_unicode_type"
    default: return nil
    }
}
