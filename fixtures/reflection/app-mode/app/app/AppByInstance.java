package app;

@dep.Mark("app-instance")
public class AppByInstance {
    static Object make() {
        return new AppByInstance();
    }
}
