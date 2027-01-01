package com.example.aot;

import org.springframework.aot.generate.Generated;
import org.springframework.beans.factory.aot.BeanInstanceSupplier;
import org.springframework.beans.factory.config.BeanDefinition;
import org.springframework.beans.factory.support.RootBeanDefinition;

/**
 * Bean definitions for {@link GreetingService}.
 */
@Generated
public class GreetingService__BeanDefinitions {
  /**
   * Get the bean instance supplier for 'greetingService'.
   */
  private static BeanInstanceSupplier<GreetingService> getGreetingServiceInstanceSupplier() {
    return BeanInstanceSupplier.<GreetingService>forConstructor(AppProperties.class, Tone.class, Clock.class)
            .withGenerator((registeredBean, args) -> new GreetingService(args.get(0), args.get(1), args.get(2)));
  }

  /**
   * Get the bean definition for 'greetingService'.
   */
  public static BeanDefinition getGreetingServiceBeanDefinition() {
    RootBeanDefinition beanDefinition = new RootBeanDefinition(GreetingService.class);
    beanDefinition.setInitMethodNames("start");
    beanDefinition.setInstanceSupplier(getGreetingServiceInstanceSupplier());
    return beanDefinition;
  }
}
