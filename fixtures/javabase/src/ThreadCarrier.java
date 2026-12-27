import jdk.internal.misc.CarrierThreadLocal;
public class ThreadCarrier {
  public static void main(String[] a) throws Exception {
    CarrierThreadLocal<String> local = new CarrierThreadLocal<>();
    System.out.println(local.isPresent());
    local.set("x");
    System.out.println(local.isPresent() + " " + local.get());
    local.remove();
    System.out.println(local.isPresent() + " " + local.get());
    ThreadLocal<Integer> plain = new ThreadLocal<>();
    plain.set(5);
    System.out.println(plain.get() + " " + Thread.currentThread().getName() + " " + (Thread.activeCount() >= 1));
  }
}
