package feature.probe;

import java.io.Serializable;

/** `LambdaMetafactory.altMetafactory` via intersection-type `Serializable` lambda. */
public final class LambdaAltProbe {
    public static void main(String[] args) {
        Runnable task = (Runnable & Serializable) () -> System.out.println("probe:alt ok");
        task.run();
    }
}