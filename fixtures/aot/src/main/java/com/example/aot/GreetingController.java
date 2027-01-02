package com.example.aot;

import java.util.Map;
import org.springframework.beans.factory.annotation.Qualifier;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class GreetingController {
    private final GreetingService service;
    private final AppProperties properties;
    private final String clockCheck;

    public GreetingController(GreetingService service, AppProperties properties,
            @Qualifier("clockCheck") String clockCheck) {
        this.service = service;
        this.properties = properties;
        this.clockCheck = clockCheck;
    }

    @GetMapping("/")
    public String home() {
        return clockCheck;
    }

    @GetMapping("/greet")
    public Greeting greet(@RequestParam(defaultValue = "world") String name) {
        return service.greet(name);
    }

    @GetMapping("/settings")
    public AppProperties settings() {
        return properties;
    }

    @PostMapping("/notes/{id}")
    public Map<String, Object> note(@PathVariable int id, @RequestBody Note note) {
        int weight = note.lines().stream().mapToInt(Note.Line::weight).sum();
        return Map.of("id", id, "title", note.title(), "weight", weight);
    }

    @PostMapping("/echo")
    public Note echo(@RequestBody Note note) {
        return note;
    }

    @ExceptionHandler(IllegalArgumentException.class)
    @ResponseStatus(HttpStatus.UNPROCESSABLE_ENTITY)
    public Map<String, String> refused(IllegalArgumentException cause) {
        return Map.of("error", cause.getMessage());
    }
}
