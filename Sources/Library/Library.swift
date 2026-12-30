/// `.sbmeta` metadata model and library-facing APIs.
///
/// `LibMeta` and its member/class/slot records live here so library consumers
/// depend on the metadata model rather than the class-file parser. Archive
/// validation and higher-level loading stay in the driver until the shared
/// compilation pipeline is extracted.
public enum Library {}
