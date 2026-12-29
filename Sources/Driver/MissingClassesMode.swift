import BuildSupport
/// What `spacebound build` does with a reference to a class that no input,
/// library, or JDK provides.
public enum MissingClassesMode: String, Sendable, Codable {
    /// Report it like any other unsupported code, so the build fails.
    case error
    /// Compile it to the `NoClassDefFoundError` the JVM throws when that code
    /// runs. For libraries with optional dependencies that are left out.
    case runtime
}
