package com.example.feed;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import java.time.LocalDate;
import org.springframework.data.annotation.Id;

public record Item(@Id Long id, @NotBlank @Size(max = 80) String title, @NotBlank String author, @Min(0) int votes,
        LocalDate created) {}
