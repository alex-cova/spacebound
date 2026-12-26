package com.example.beta;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;

@Configuration
public class Greeters {
    @Bean
    @Profile("!formal")
    Greeter casual() {
        return name -> "Hi, " + name;
    }

    @Bean
    @Profile("formal")
    Greeter formal() {
        return name -> "Good day, " + name;
    }
}
