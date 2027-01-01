package com.example.aot;

import org.springframework.aot.generate.Generated;
import org.springframework.beans.factory.config.BeanDefinition;
import org.springframework.beans.factory.support.RootBeanDefinition;

/**
 * Bean definitions for {@link AotApplication}.
 */
@Generated
public class AotApplication__BeanDefinitions {
  /**
   * Get the bean definition for 'aotApplication'.
   */
  public static BeanDefinition getAotApplicationBeanDefinition() {
    RootBeanDefinition beanDefinition = new RootBeanDefinition(AotApplication.class);
    beanDefinition.setInstanceSupplier(AotApplication::new);
    return beanDefinition;
  }
}
