package com.example.aot;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;

public record Order(@NotBlank String item, @Min(1) int count) {}
