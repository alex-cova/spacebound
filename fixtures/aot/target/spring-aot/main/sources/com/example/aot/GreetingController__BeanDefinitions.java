package com.example.aot;

import java.lang.String;
import org.springframework.aot.generate.Generated;
import org.springframework.beans.factory.aot.BeanInstanceSupplier;
import org.springframework.beans.factory.config.BeanDefinition;
import org.springframework.beans.factory.support.RootBeanDefinition;

/**
 * Bean definitions for {@link GreetingController}.
 */
@Generated
public class GreetingController__BeanDefinitions {
  /**
   * Get the bean instance supplier for 'greetingController'.
   */
  private static BeanInstanceSupplier<GreetingController> getGreetingControllerInstanceSupplier() {
    return BeanInstanceSupplier.<GreetingController>forConstructor(GreetingService.class, AppProperties.class, String.class)
            .withGenerator((registeredBean, args) -> new GreetingController(args.get(0), args.get(1), args.get(2)));
  }

  /**
   * Get the bean definition for 'greetingController'.
   */
  public static BeanDefinition getGreetingControllerBeanDefinition() {
    RootBeanDefinition beanDefinition = new RootBeanDefinition(GreetingController.class);
    beanDefinition.setInstanceSupplier(getGreetingControllerInstanceSupplier());
    return beanDefinition;
  }
}
