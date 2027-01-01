package com.example.aot;

import java.lang.Class;
import java.lang.String;
import org.springframework.aot.generate.Generated;
import org.springframework.beans.factory.BeanFactory;
import org.springframework.beans.factory.config.BeanDefinition;
import org.springframework.beans.factory.support.InstanceSupplier;
import org.springframework.beans.factory.support.RegisteredBean;
import org.springframework.beans.factory.support.RootBeanDefinition;
import org.springframework.boot.context.properties.ConstructorBound;
import org.springframework.boot.context.properties.bind.BindMethod;

/**
 * Bean definitions for {@link AppProperties}.
 */
@Generated
public class AppProperties__BeanDefinitions {
  /**
   * Get the bean instance for 'app-com.example.aot.AppProperties'.
   */
  private static AppProperties getAppPropertiesInstance(RegisteredBean registeredBean) {
    BeanFactory beanFactory = registeredBean.getBeanFactory();
    String beanName = registeredBean.getBeanName();
    Class<?> beanClass = registeredBean.getBeanClass();
    return (AppProperties) ConstructorBound.from(beanFactory, beanName, beanClass);
  }

  /**
   * Get the bean definition for 'appProperties'.
   */
  public static BeanDefinition getAppPropertiesBeanDefinition() {
    RootBeanDefinition beanDefinition = new RootBeanDefinition(AppProperties.class);
    beanDefinition.setAttribute("org.springframework.boot.context.properties.bind.BindMethod", BindMethod.VALUE_OBJECT);
    beanDefinition.setInstanceSupplier(InstanceSupplier.of(AppProperties__BeanDefinitions::getAppPropertiesInstance));
    return beanDefinition;
  }
}
