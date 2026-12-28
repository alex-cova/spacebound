package com.example.feed;

import java.util.concurrent.atomic.AtomicInteger;
import org.springframework.cache.annotation.Cacheable;
import org.springframework.stereotype.Service;
import reactor.core.publisher.Mono;

@Service
public class Counter {
    private final AtomicInteger calls = new AtomicInteger();

    @Cacheable("counts")
    public Mono<Integer> count(String text) {
        return Mono.fromSupplier(() -> text.length() * 100 + calls.incrementAndGet()).cache();
    }
}
