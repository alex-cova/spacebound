package com.example.beta;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;

@SpringBootApplication
@ConfigurationPropertiesScan
public class BetaApplication {
    public static void main(String[] args) {
        SpringApplication.run(BetaApplication.class, args);
    }
}
