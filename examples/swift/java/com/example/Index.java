package com.example;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TreeMap;

/** Finds pages by their words. Swift makes these objects and holds them. */
public class Index {
    /** What the index knows of a page. */
    public record Page(String title, int words) { }

    private final Map<String, List<Page>> pages = new TreeMap<>();

    public Index add(String title, String text) {
        String[] words = text.toLowerCase(Locale.ROOT).split("\\W+");
        Page page = new Page(title, words.length);
        for (String word : words) {
            List<Page> found = pages.computeIfAbsent(word, key -> new ArrayList<>());
            if (!found.contains(page)) found.add(page);
        }
        return this;
    }

    public List<Page> find(String word) {
        return pages.getOrDefault(word.toLowerCase(Locale.ROOT), List.of());
    }

    /** In how many pages each word is. */
    public Map<String, Integer> counts() {
        Map<String, Integer> counts = new TreeMap<>();
        pages.forEach((word, found) -> counts.put(word, found.size()));
        return counts;
    }
}
