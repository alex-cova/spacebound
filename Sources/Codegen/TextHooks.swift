/// Runtime functions for `java.util.Locale` and `java.util.regex`, which the
/// runtime implements.
func textFunction(owner: String, name: String, descriptor: String, isStatic: Bool) -> String? {
    switch owner {
    case localeOwner: return localeFunction(name: name, descriptor: descriptor)
    case "java/util/regex/Pattern": return patternFunction(name: name, descriptor: descriptor)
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
    case ("quoteReplacement", _): return "spacebound_quote_replacement"
    case ("replaceAll", "(\(text))\(text)"): return "spacebound_matcher_replace_all"
    case ("replaceFirst", "(\(text))\(text)"): return "spacebound_matcher_replace_first"
    case ("appendReplacement", _): return "spacebound_matcher_append_replacement"
    case ("appendTail", _): return "spacebound_matcher_append_tail"
    default: return nil
    }
}

extension MethodEmitter {
    /// `String.join(delimiter, elements)`: what a stream of the elements collects
    /// with `Collectors.joining`.
    mutating func emitJoinIterable(depth: inout Int, offset: Int) throws {
        syncLine(at: offset)
        let elements = try popSlot(depth: &depth)
        let delimiter = try popSlot(depth: &depth)
        let separator = try emitNullCheck(delimiter, offset: offset)
        let receiver = try emitNullCheck(elements, offset: offset)
        let iterator = callbackSlot("iterator", "()Ljava/util/Iterator;")
        let hasNext = callbackSlot("hasNext", "()Z")
        let next = callbackSlot("next", "()Ljava/lang/Object;")
        let text = fresh("%sj")
        declares.insert("declare ptr @spacebound_string_join_iterable(ptr, ptr, i32, i32, i32)")
        emit(
            "  \(text) = call ptr @spacebound_string_join_iterable(ptr \(separator), ptr \(receiver), i32 \(iterator), i32 \(hasNext), i32 \(next))")
        pushPtr(text, depth: &depth)
        emitPendingCheck(at: offset)
    }
}
