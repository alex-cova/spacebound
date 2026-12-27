/// The native methods of `sun.util.locale.provider.HostLocaleProviderAdapterImpl`.
/// The runtime implements them with Core Foundation, as the JDK does on macOS.
func hostLocaleFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("getDefaultLocale", "(I)Ljava/lang/String;"):
        return "spacebound_host_locale_get_default"
    case ("getDateTimePatternNative", "(IILjava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_date_time_pattern"
    case ("getCalendarID", "(Ljava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_calendar_id"
    case ("getNumberPatternNative", "(ILjava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_number_pattern"
    case ("getAmPmStrings", "(Ljava/lang/String;[Ljava/lang/String;)[Ljava/lang/String;"):
        return "spacebound_host_locale_get_am_pm"
    case ("getEras", "(Ljava/lang/String;[Ljava/lang/String;)[Ljava/lang/String;"):
        return "spacebound_host_locale_get_eras"
    case ("getMonths", "(Ljava/lang/String;[Ljava/lang/String;)[Ljava/lang/String;"):
        return "spacebound_host_locale_get_months"
    case ("getShortMonths", "(Ljava/lang/String;[Ljava/lang/String;)[Ljava/lang/String;"):
        return "spacebound_host_locale_get_short_months"
    case ("getWeekdays", "(Ljava/lang/String;[Ljava/lang/String;)[Ljava/lang/String;"):
        return "spacebound_host_locale_get_weekdays"
    case ("getShortWeekdays", "(Ljava/lang/String;[Ljava/lang/String;)[Ljava/lang/String;"):
        return "spacebound_host_locale_get_short_weekdays"
    case ("getCurrencySymbol", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_currency_symbol"
    case ("getDecimalSeparator", "(Ljava/lang/String;C)C"):
        return "spacebound_host_locale_get_decimal_separator"
    case ("getGroupingSeparator", "(Ljava/lang/String;C)C"):
        return "spacebound_host_locale_get_grouping_separator"
    case ("getInfinity", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_infinity"
    case ("getInternationalCurrencySymbol", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_international_currency_symbol"
    case ("getMinusSign", "(Ljava/lang/String;C)C"):
        return "spacebound_host_locale_get_minus_sign"
    case ("getMonetaryDecimalSeparator", "(Ljava/lang/String;C)C"):
        return "spacebound_host_locale_get_monetary_decimal_separator"
    case ("getNaN", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_nan"
    case ("getPercent", "(Ljava/lang/String;C)C"):
        return "spacebound_host_locale_get_percent"
    case ("getPerMill", "(Ljava/lang/String;C)C"):
        return "spacebound_host_locale_get_per_mill"
    case ("getZeroDigit", "(Ljava/lang/String;C)C"):
        return "spacebound_host_locale_get_zero_digit"
    case ("getExponentSeparator", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_exponent_separator"
    case ("getCalendarInt", "(Ljava/lang/String;I)I"):
        return "spacebound_host_locale_get_calendar_int"
    case ("getCalendarDisplayStrings", "(Ljava/lang/String;II)[Ljava/lang/String;"):
        return "spacebound_host_locale_get_calendar_display_strings"
    case ("getDisplayString", "(Ljava/lang/String;ILjava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_display_string"
    case ("getTimeZoneDisplayString", "(Ljava/lang/String;ILjava/lang/String;)Ljava/lang/String;"):
        return "spacebound_host_locale_get_time_zone_display_string"
    default:
        return nil
    }
}
