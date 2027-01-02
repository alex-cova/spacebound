package com.example.aot;

/** Behind a proxy of the JDK, which also runs the default method. */
public interface Greeter {
    String greet(String name);

    default String twice(String name) {
        return greet(name) + " " + greet(name);
    }
}
