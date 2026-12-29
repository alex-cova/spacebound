package com.example.demo.web;

import java.time.Instant;
import java.util.Map;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class HealthController {

	@GetMapping("/api/health")
	public Map<String, Object> health() {
		return Map.of("status", "UP", "time", Instant.now().toString());
	}

	@GetMapping("/")
	public Map<String, Object> root() {
		return Map.of(
				"app", "demo",
				"health", "/api/health",
				"products", "/api/products");
	}
}
