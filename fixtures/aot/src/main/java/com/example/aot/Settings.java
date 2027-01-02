package com.example.aot;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;

@Configuration
public class Settings {
    @Bean
    Clock clock() {
        return new Clock("UTC");
    }

    // Calls the factory method above: Spring gives back the one bean.
    @Bean
    String clockCheck() {
        return clock() == clock() ? "one clock" : "several clocks";
    }

    // Spring decides which of these exists when it generates the code, not when the program starts.
    @Bean
    @Profile("!formal")
    Tone casual() {
        return text -> text + "!";
    }

    @Bean
    @Profile("formal")
    Tone formal() {
        return text -> text + ".";
    }
}
