package com.example.aot;

import java.lang.String;
import org.springframework.aot.generate.Generated;
import org.springframework.beans.factory.aot.BeanInstanceSupplier;
import org.springframework.beans.factory.config.BeanDefinition;
import org.springframework.beans.factory.support.RootBeanDefinition;
import org.springframework.context.annotation.ConfigurationClassUtils;

/**
 * Bean definitions for {@link Settings}.
 */
@Generated
public class Settings__BeanDefinitions {
  /**
   * Get the bean definition for 'settings'.
   */
  public static BeanDefinition getSetTingsBeanDefinition() {
    RootBeanDefinition beanDefinition = new RootBeanDefinition(Settings.class);
    beanDefinition.setTargetType(Settings.class);
    ConfigurationClassUtils.initializeConfigurationClass(Settings.class);
    beanDefinition.setInstanceSupplier(Settings$$SpringCGLIB$$0::new);
    return beanDefinition;
  }

  /**
   * Get the bean instance supplier for 'clock'.
   */
  private static BeanInstanceSupplier<Clock> getClockInstanceSupplier() {
    return BeanInstanceSupplier.<Clock>forFactoryMethod(Settings$$SpringCGLIB$$0.class, "clock")
            .withGenerator((registeredBean) -> registeredBean.getBeanFactory().getBean("settings", Settings.class).clock());
  }

  /**
   * Get the bean definition for 'clock'.
   */
  public static BeanDefinition getClockBeanDefinition() {
    RootBeanDefinition beanDefinition = new RootBeanDefinition(Clock.class);
    beanDefinition.setFactoryBeanName("settings");
    beanDefinition.setInstanceSupplier(getClockInstanceSupplier());
    return beanDefinition;
  }

  /**
   * Get the bean instance supplier for 'clockCheck'.
   */
  private static BeanInstanceSupplier<String> getClockCheckInstanceSupplier() {
    return BeanInstanceSupplier.<String>forFactoryMethod(Settings$$SpringCGLIB$$0.class, "clockCheck")
            .withGenerator((registeredBean) -> registeredBean.getBeanFactory().getBean("settings", Settings.class).clockCheck());
  }

  /**
   * Get the bean definition for 'clockCheck'.
   */
  public static BeanDefinition getClockCheckBeanDefinition() {
    RootBeanDefinition beanDefinition = new RootBeanDefinition(String.class);
    beanDefinition.setFactoryBeanName("settings");
    beanDefinition.setInstanceSupplier(getClockCheckInstanceSupplier());
    return beanDefinition;
  }

  /**
   * Get the bean instance supplier for 'casual'.
   */
  private static BeanInstanceSupplier<Tone> getCasualInstanceSupplier() {
    return BeanInstanceSupplier.<Tone>forFactoryMethod(Settings$$SpringCGLIB$$0.class, "casual")
            .withGenerator((registeredBean) -> registeredBean.getBeanFactory().getBean("settings", Settings.class).casual());
  }

  /**
   * Get the bean definition for 'casual'.
   */
  public static BeanDefinition getCasualBeanDefinition() {
    RootBeanDefinition beanDefinition = new RootBeanDefinition(Tone.class);
    beanDefinition.setFactoryBeanName("settings");
    beanDefinition.setInstanceSupplier(getCasualInstanceSupplier());
    return beanDefinition;
  }
}
