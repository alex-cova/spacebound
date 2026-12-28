package sun.util.resources;

import java.util.Locale;

/** The names of languages, scripts and countries, from the classes that the JDK has for ten languages. */
final class LocaleNameTexts {
    static OpenListResourceBundle of(Locale locale) {
        return NameTexts.of(locale, LocaleNameTexts::find, new LocaleNames());
    }

    private static Class<?> find(String locale) throws ClassNotFoundException {
        return switch (locale) {
            case "" -> Class.forName("sun.util.resources.cldr.LocaleNames");
            case "en" -> Class.forName("sun.util.resources.cldr.LocaleNames_en");
            case "de" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_de");
            case "de_AT" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_de_AT");
            case "de_CH" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_de_CH");
            case "en_001" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_en_001");
            case "en_AU" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_en_AU");
            case "en_CA" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_en_CA");
            case "en_GB" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_en_GB");
            case "en_IN" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_en_IN");
            case "es" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es");
            case "es_419" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_419");
            case "es_AR" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_AR");
            case "es_BO" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_BO");
            case "es_CL" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_CL");
            case "es_CO" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_CO");
            case "es_CR" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_CR");
            case "es_DO" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_DO");
            case "es_EC" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_EC");
            case "es_GT" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_GT");
            case "es_HN" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_HN");
            case "es_MX" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_MX");
            case "es_NI" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_NI");
            case "es_PA" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_PA");
            case "es_PE" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_PE");
            case "es_PR" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_PR");
            case "es_PY" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_PY");
            case "es_SV" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_SV");
            case "es_US" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_US");
            case "es_VE" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_es_VE");
            case "fr" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_fr");
            case "fr_BE" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_fr_BE");
            case "fr_CA" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_fr_CA");
            case "fr_CH" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_fr_CH");
            case "it" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_it");
            case "ja" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_ja");
            case "ko" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_ko");
            case "ko_KP" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_ko_KP");
            case "pt" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_pt");
            case "pt_PT" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_pt_PT");
            case "zh" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_zh");
            case "zh_Hant" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_zh_Hant");
            case "zh_Hant_HK" -> Class.forName("sun.util.resources.cldr.ext.LocaleNames_zh_Hant_HK");
            default -> null;
        };
    }
}
