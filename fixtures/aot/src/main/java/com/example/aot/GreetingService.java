package com.example.aot;

import jakarta.annotation.PostConstruct;
import org.springframework.stereotype.Service;

@Service
public class GreetingService {
    private final AppProperties properties;
    private final Tone tone;
    private final Clock clock;
    private String state = "made";

    public GreetingService(AppProperties properties, Tone tone, Clock clock) {
        this.properties = properties;
        this.tone = tone;
        this.clock = clock;
    }

    @PostConstruct
    void start() {
        state = "started";
    }

    public Greeting greet(String name) {
        if (name.length() > properties.limit()) {
            throw new IllegalArgumentException("name is longer than " + properties.limit());
        }
        return new Greeting(tone.apply(properties.greeting() + ", " + name), clock.tick(), state);
    }
}
