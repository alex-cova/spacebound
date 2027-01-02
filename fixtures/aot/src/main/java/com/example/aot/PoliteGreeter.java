package com.example.aot;

import org.springframework.stereotype.Component;

@Component
public class PoliteGreeter implements Greeter {
    @Override
    @Traced("polite")
    public String greet(String name) {
        return "Dear " + name;
    }
}
