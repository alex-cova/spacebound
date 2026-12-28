/// The native methods of smaller modules of the JDK: socket options of the
/// system, the user of the process, and the age of the last collection, which
/// RMI asks for.
func moduleFunction(owner: String, name: String) -> String? {
    switch owner {
    case "jdk/net/LinuxSocketOptions", "jdk/net/MacOSXSocketOptions":
        return [
            "setquickack0": "spacebound_option_set_quick_ack", "getquickack0": "spacebound_option_get_quick_ack",
            "quickacksupported0": "spacebound_option_has_quick_ack",
            "keepaliveoptionssupported0": "spacebound_option_has_keep_alive",
            "settcpkeepaliveprobes0": "spacebound_option_set_keep_alive_probes",
            "gettcpkeepaliveprobes0": "spacebound_option_get_keep_alive_probes",
            "settcpkeepalivetime0": "spacebound_option_set_keep_alive_time",
            "gettcpkeepalivetime0": "spacebound_option_get_keep_alive_time",
            "settcpkeepaliveintvl0": "spacebound_option_set_keep_alive_interval",
            "gettcpkeepaliveintvl0": "spacebound_option_get_keep_alive_interval",
            "incomingnapiidsupported0": "spacebound_option_has_napi_id",
            "getincomingnapiid0": "spacebound_option_get_napi_id",
            "ipdontfragmentsupported0": "spacebound_option_has_dont_fragment",
            "setipdontfragment0": "spacebound_option_set_dont_fragment",
            "getipdontfragment0": "spacebound_option_get_dont_fragment",
            "getsopeercred0": "spacebound_option_get_peer",
            // The JDKs for the two systems do not spell them the same.
        ][name.lowercased()]
    case "sun/rmi/transport/GC": return name == "maxObjectInspectionAge" ? "spacebound_collection_age" : nil
    case "com/sun/security/auth/module/UnixSystem":
        return ["name": "spacebound_user_name", "ids": "spacebound_user_ids"][name]
    default: return nil
    }
}

/// These classes load a library of the JDK with their native methods.
func moduleCallerFunction(caller: String, owner: String, name: String) -> String? {
    guard owner == "java/lang/System", name == "loadLibrary",
        ["jdk/net/", "sun/rmi/transport/GC"].contains(where: caller.hasPrefix)
    else { return nil }
    return "spacebound_ignore_library"
}
