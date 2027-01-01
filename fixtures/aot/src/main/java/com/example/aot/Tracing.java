package com.example.aot;

import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.springframework.stereotype.Component;

@Aspect
@Component
public class Tracing {
    @Around("@annotation(traced)")
    public Object around(ProceedingJoinPoint point, Traced traced) throws Throwable {
        return traced.value() + "(" + point.getSignature().getName() + " " + point.proceed() + ")";
    }
}
