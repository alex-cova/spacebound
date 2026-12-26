import Analysis
import ClassFile

/// Runtime functions for `java.util.Locale` and `java.util.regex`, which the
/// runtime implements.
func textFunction(owner: String, name: String, descriptor: String, isStatic: Bool) -> String? {
    switch owner {
    case localeOwner: return localeFunction(name: name, descriptor: descriptor)
    case "java/util/regex/Pattern": return patternFunction(name: name, descriptor: descriptor)
    case "java/util/regex/PatternMethods": return name == "groupNames" ? "spacebound_pattern_group_names" : nil
    case "java/util/regex/Matcher": return matcherFunction(name: name, descriptor: descriptor)
    default: return nil
    }
}

private let text = "Ljava/lang/String;"
private let locale = "Ljava/util/Locale;"
private let matcher = "Ljava/util/regex/Matcher;"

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
    case ("getAvailableLocales", _): return "spacebound_available_locales"
    case ("forLanguageTag", _): return "spacebound_locale_for_language_tag"
    case ("toLanguageTag", _): return "spacebound_locale_to_language_tag"
    case ("getScript", _): return "spacebound_locale_get_script"
    case ("hasExtensions", _): return "spacebound_locale_has_extensions"
    case ("getUnicodeLocaleType", _): return "spacebound_locale_unicode_type"
    default: return nil
    }
}

private func patternFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("compile", "(\(text)I)Ljava/util/regex/Pattern;"): return "spacebound_pattern_compile_flags"
    case ("quote", _): return "spacebound_pattern_quote"
    case ("pattern", _), ("toString", _): return "spacebound_pattern_text"
    case ("flags", _): return "spacebound_pattern_flags"
    case ("split", "(Ljava/lang/CharSequence;)[\(text)"): return "spacebound_pattern_split"
    case ("split", "(Ljava/lang/CharSequence;I)[\(text)"): return "spacebound_pattern_split_limit"
    default: return nil
    }
}

private func matcherFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("find", "(I)Z"): return "spacebound_matcher_find_from"
    case ("lookingAt", _): return "spacebound_matcher_looking_at"
    case ("groupCount", _): return "spacebound_matcher_group_count"
    case ("group", "(I)\(text)"): return "spacebound_matcher_group_text"
    case ("start", "(I)I"): return "spacebound_matcher_group_start"
    case ("end", "(I)I"): return "spacebound_matcher_group_end"
    case ("group", "(\(text))\(text)"): return "spacebound_matcher_named_text"
    case ("start", "(\(text))I"): return "spacebound_matcher_named_start"
    case ("end", "(\(text))I"): return "spacebound_matcher_named_end"
    case ("regionStart", _): return "spacebound_matcher_region_start"
    case ("regionEnd", _): return "spacebound_matcher_region_end"
    case ("reset", "()\(matcher)"): return "spacebound_matcher_reset"
    case ("reset", _): return "spacebound_matcher_reset_input"
    case ("region", _): return "spacebound_matcher_region"
    case ("pattern", _): return "spacebound_matcher_pattern"
    case ("usePattern", _): return "spacebound_matcher_use_pattern"
    case ("useTransparentBounds", _): return "spacebound_matcher_use_transparent"
    case ("useAnchoringBounds", _): return "spacebound_matcher_use_anchoring"
    case ("hasTransparentBounds", _): return "spacebound_matcher_has_transparent"
    case ("hasAnchoringBounds", _): return "spacebound_matcher_has_anchoring"
    case ("toString", _): return "spacebound_matcher_to_string"
    case ("hitEnd", _): return "spacebound_matcher_hit_end"
    case ("requireEnd", _): return "spacebound_matcher_require_end"
    case ("quoteReplacement", _): return "spacebound_quote_replacement"
    case ("replaceAll", "(\(text))\(text)"): return "spacebound_matcher_replace_all"
    case ("replaceFirst", "(\(text))\(text)"): return "spacebound_matcher_replace_first"
    case ("appendReplacement", _): return "spacebound_matcher_append_replacement"
    case ("appendTail", _): return "spacebound_matcher_append_tail"
    default: return nil
    }
}

extension ModuleGen {
    /// The runtime reads regular expressions, and throws the JDK's exception for
    /// a wrong one if the program names that class.
    mutating func emitPatternErrorAdoption(meta: String) {
        let constructor = patternErrorConstructor
        guard classFile.thisClass == constructor.className, context.compiledMethods?.contains(constructor) ?? true,
            let layout = try? instanceLayout(
                of: constructor.className, hierarchy: context.hierarchy,
                context: MethodContext(className: constructor.className, methodName: "<clinit>", descriptor: "()V"))
        else { return }
        let function = mangleMethod(
            className: constructor.className, name: constructor.name, descriptor: constructor.descriptor)
        emit("  call void @spacebound_adopt_pattern_error(ptr @\(meta), ptr @\(function), i64 \(layout.size))")
    }
}
