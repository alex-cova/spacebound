package com.example.aot;

import java.util.List;

public record Note(String title, List<Line> lines) {
    public record Line(String text, int weight) {}
}
