package com.example.aot;

import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.ServiceLoader;
import java.util.TreeMap;
import org.springframework.context.MessageSource;
import org.springframework.core.io.ClassPathResource;
import org.springframework.http.HttpStatus;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.method.annotation.HandlerMethodValidationException;

@RestController
@Validated
public class FeatureController {
    private final MessageSource messages;

    public FeatureController(MessageSource messages) {
        this.messages = messages;
    }

    @GetMapping("/shapes")
    public List<Shape> shapes() {
        return List.of(new Shape.Circle(1), new Shape.Square(2));
    }

    @PostMapping("/shapes")
    public List<Double> areas(@RequestBody List<Shape> shapes) {
        return shapes.stream().map(Shape::area).toList();
    }

    @PostMapping("/orders")
    public Order order(@Valid @RequestBody Order order) {
        return order;
    }

    @GetMapping("/boxes/{size}")
    public Map<String, Integer> box(@PathVariable @Max(10) int size) {
        return Map.of("size", size);
    }

    @GetMapping("/hello")
    public String hello(Locale locale) {
        return messages.getMessage("hello", null, locale);
    }

    @GetMapping("/words")
    public String words() throws IOException {
        try (var in = new ClassPathResource("data/words.txt").getInputStream()) {
            return new String(in.readAllBytes(), StandardCharsets.UTF_8);
        }
    }

    @GetMapping("/units")
    public List<String> units() {
        return ServiceLoader.load(Unit.class).stream().map(unit -> unit.get().name()).toList();
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)
    @ResponseStatus(HttpStatus.BAD_REQUEST)
    public Map<String, String> invalid(MethodArgumentNotValidException cause) {
        var fields = new TreeMap<String, String>();
        cause.getBindingResult().getFieldErrors()
                .forEach(error -> fields.put(error.getField(), error.getDefaultMessage()));
        return fields;
    }

    @ExceptionHandler({HandlerMethodValidationException.class, jakarta.validation.ConstraintViolationException.class})
    @ResponseStatus(HttpStatus.CONFLICT)
    public Map<String, String> refused(Exception cause) {
        return Map.of("refused", cause.getClass().getSimpleName());
    }
}
