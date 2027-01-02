package com.example.aot;

import java.util.List;
import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties("app")
public record AppProperties(String greeting, int limit, List<String> tags) {}
