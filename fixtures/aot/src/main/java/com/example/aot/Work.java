package com.example.aot;

import java.util.concurrent.CompletableFuture;
import java.util.concurrent.atomic.AtomicInteger;
import org.springframework.cache.annotation.Cacheable;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Service;

@Service
public class Work {
    private final AtomicInteger computed = new AtomicInteger();

    @Cacheable("squares")
    public String square(int number) {
        return number * number + " computed " + computed.incrementAndGet();
    }

    @Async
    public CompletableFuture<String> elsewhere(String name) {
        return CompletableFuture.completedFuture(name + " on " + Thread.currentThread().getName().replaceAll("\\d+$", "N"));
    }
}
