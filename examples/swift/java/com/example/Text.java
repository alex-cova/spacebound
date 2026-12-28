package com.example;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.text.Normalizer;
import java.util.Arrays;
import java.util.Locale;
import java.util.TreeMap;
import java.util.stream.Collectors;

/** A small Java library. Swift calls its public static methods. */
public class Text {
    /** "Crème Brûlée!" becomes "creme-brulee". */
    public static String slug(String title) {
        return Normalizer.normalize(title, Normalizer.Form.NFD)
            .replaceAll("\\p{M}", "")
            .toLowerCase(Locale.ROOT)
            .replaceAll("[^a-z0-9]+", "-")
            .replaceAll("^-|-$", "");
    }

    /** How often each word is in a text, as "word count" lines. */
    public static String wordCounts(String text) {
        return Arrays.stream(text.toLowerCase(Locale.ROOT).split("\\W+"))
            .collect(Collectors.groupingBy(word -> word, TreeMap::new, Collectors.counting()))
            .entrySet().stream()
            .map(entry -> entry.getKey() + " " + entry.getValue())
            .collect(Collectors.joining("\n"));
    }

    public static byte[] sha256(byte[] bytes) throws Exception {
        return MessageDigest.getInstance("SHA-256").digest(bytes);
    }

    public static int parse(String number) {
        return Integer.parseInt(number);
    }

    public static byte[] utf16(String text) {
        return text.getBytes(StandardCharsets.UTF_16LE);
    }
}
