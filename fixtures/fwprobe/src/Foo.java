package com.example.lib;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Library annotation, deliberately absent from the image under test. */
@Retention(RetentionPolicy.RUNTIME)
public @interface Foo {
    String value();
}
