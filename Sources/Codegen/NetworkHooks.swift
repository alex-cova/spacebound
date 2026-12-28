import Analysis
import ClassFile

private let inetAddress = "java/net/InetAddress"
private let builtInResolver = "BUILTIN_RESOLVER"
private let resolver = "Ljava/net/spi/InetAddressResolver;"
private let logger = "sun/util/logging/PlatformLogger"
private let net = "sun/nio/ch/Net"
private let nativeThread = "sun/nio/ch/NativeThread"

/// The JDK's own `InetAddress`, `Socket`, `ServerSocket` and `http` client
/// compile when a program names them. These are the native methods behind
/// them. A `FileDescriptor` arrives as the address of its number; see
/// `fileSystemArgument`.
func networkFunction(owner: String, name: String) -> String? {
    switch owner {
    case net: return networkSocketFunction(name: name)
    case "sun/nio/ch/SocketDispatcher":
        return [
            "read0": "spacebound_net_read", "write0": "spacebound_net_write",
            "readv0": "spacebound_channels_readv", "writev0": "spacebound_channels_writev",
        ][name]
    case "sun/nio/ch/UnixDispatcher":
        return ["close0": "spacebound_net_close", "preClose0": "spacebound_net_pre_close"][name]
    case "sun/nio/ch/IOUtil":
        return [
            "configureBlocking": "spacebound_net_configure_blocking", "makePipe": "spacebound_channels_pipe",
            "write1": "spacebound_channels_write_byte", "drain": "spacebound_channels_drain",
            "drain1": "spacebound_channels_drain_byte", "fdLimit": "spacebound_channels_limit",
            "randomBytes": "spacebound_channel_random_bytes",
        ][name]
    case "sun/nio/ch/FileDispatcherImpl": return name == "closeIntFD" ? "spacebound_channel_close" : nil
    case "sun/nio/ch/EventFD":
        return ["eventfd0": "spacebound_channels_event_fd", "set0": "spacebound_channels_event_set"][name]
    // The one of the JDK's system is there.
    case "sun/nio/ch/EPoll":
        return [
            "eventSize": "spacebound_epoll_size", "eventsOffset": "spacebound_epoll_events",
            "dataOffset": "spacebound_epoll_data", "create": "spacebound_epoll_create",
            "ctl": "spacebound_epoll_ctl", "wait": "spacebound_epoll_wait",
        ][name]
    case "sun/nio/ch/KQueue":
        return [
            "keventSize": "spacebound_kqueue_size", "identOffset": "spacebound_kqueue_ident",
            "filterOffset": "spacebound_kqueue_filter", "flagsOffset": "spacebound_kqueue_flags",
            "create": "spacebound_kqueue_create", "register": "spacebound_kqueue_register",
            "poll": "spacebound_kqueue_poll",
        ][name]
    case "sun/nio/ch/DatagramChannelImpl":
        return [
            "receive0": "spacebound_datagram_receive", "send0": "spacebound_datagram_send",
            "disconnect0": "spacebound_datagram_disconnect",
        ][name]
    case "sun/nio/ch/DatagramDispatcher":
        return [
            "read0": "spacebound_datagram_read", "readv0": "spacebound_datagram_readv",
            "write0": "spacebound_datagram_write", "writev0": "spacebound_datagram_writev",
            "dup0": "spacebound_datagram_dup",
        ][name]
    case "sun/nio/ch/NativeSocketAddress":
        return [
            "AFINET": "spacebound_datagram_family4", "AFINET6": "spacebound_datagram_family6",
            "sizeofSockAddr4": "spacebound_datagram_size4", "sizeofSockAddr6": "spacebound_datagram_size6",
            "sizeofFamily": "spacebound_datagram_family_size", "offsetFamily": "spacebound_datagram_family_at",
            "offsetSin4Port": "spacebound_datagram_port4", "offsetSin4Addr": "spacebound_datagram_address4",
            "offsetSin6Port": "spacebound_datagram_port6", "offsetSin6Addr": "spacebound_datagram_address6",
            "offsetSin6ScopeId": "spacebound_datagram_scope6", "offsetSin6FlowInfo": "spacebound_datagram_flow6",
        ][name]
    case "sun/nio/ch/UnixDomainSockets":
        return [
            "init": "spacebound_unix_socket_supported", "socket0": "spacebound_unix_socket",
            "bind0": "spacebound_unix_bind", "connect0": "spacebound_unix_connect",
            "accept0": "spacebound_unix_accept", "localAddress0": "spacebound_unix_local_address",
        ][name]
    case "sun/nio/ch/UnixAsynchronousSocketChannelImpl":
        return name == "checkConnect" ? "spacebound_net_check_connect" : nil
    case "sun/nio/ch/InheritedChannel":
        return [
            "dup": "spacebound_inherited_dup", "dup2": "spacebound_inherited_dup2",
            "open0": "spacebound_inherited_open", "close0": "spacebound_inherited_close",
            "soType0": "spacebound_inherited_type", "addressFamily": "spacebound_inherited_family",
            "inetPeerAddress0": "spacebound_inherited_peer", "peerPort0": "spacebound_inherited_peer_port",
            "unixPeerAddress0": "spacebound_inherited_peer_path", "isConnected": "spacebound_inherited_connected",
        ][name]
    // `close` on another thread wakes one that is blocked.
    case nativeThread:
        return [
            "signal": "spacebound_net_wake", "signal0": "spacebound_net_wake",
            "current": "spacebound_net_current_thread", "current0": "spacebound_net_current_thread",
        ][name]
    case inetAddress:
        return [
            "isIPv4Available": "spacebound_net_ipv4", "isIPv6Supported": "spacebound_net_ipv6",
            // The built-in resolver, unless `CodegenContext.hasHostResolverProvider`
            // makes the call go to the JDK's ServiceLoader path.
            "resolver": "spacebound_net_resolver",
        ][name]
    // Adds the address to the message, if a security property says to.
    case "sun/net/util/SocketExceptions": return name == "of" ? "spacebound_net_same_exception" : nil
    // `InetAddressImpl` is the interface that both implement.
    case "java/net/Inet4AddressImpl", "java/net/Inet6AddressImpl", "java/net/InetAddressImpl":
        if name == "isReachable0" {
            return owner.contains("6") ? "spacebound_inet6_reachable" : "spacebound_inet4_reachable"
        }
        return [
            "getLocalHostName": "spacebound_net_host_name", "getHostByAddr": "spacebound_net_host_of",
            "lookupAllHostAddr": owner.contains("6") ? "spacebound_net_lookup" : "spacebound_net_lookup_ipv4",
        ][name]
    case "sun/security/ssl/SystemTLS":
        return [
            "open": "spacebound_tls_open", "offer": "spacebound_tls_offer",
            "chosen": "spacebound_tls_chosen", "handshake": "spacebound_tls_handshake", "read": "spacebound_tls_read",
            "write": "spacebound_tls_write", "available": "spacebound_tls_available",
            "input": "spacebound_tls_input", "output": "spacebound_tls_output",
            "hasOutput": "spacebound_tls_has_output", "close": "spacebound_tls_close",
            "free": "spacebound_tls_free", "suite": "spacebound_tls_suite", "version": "spacebound_tls_version",
            "sessionId": "spacebound_tls_session_id", "certificate": "spacebound_tls_certificate",
            "failure": "spacebound_tls_failure", "failureText": "spacebound_tls_failure_text",
        ][name]
    case "sun/nio/ch/PollSelectorImpl": return name == "poll" ? "spacebound_net_poll_selector" : nil
    case "sun/net/dns/ResolverConfigurationImpl":
        return name == "fallbackDomain0" ? "spacebound_net_fallback_domain" : nil
    case "sun/net/sdp/SdpSupport":
        return name == "create0" ? "spacebound_sdp_create"
            : name == "convert0" ? "spacebound_sdp_convert" : nil
    case "sun/nio/fs/MacOSXNativeDispatcher":
        return name == "normalizepath" ? "spacebound_nio_normalize_path" : nil
    case "sun/nio/fs/UTIFileTypeDetector":
        return name == "probe0" ? "spacebound_nio_probe_type" : nil
    case logger: return name == "isLoggable" ? "spacebound_net_is_logged" : nil
    case "java/net/NetworkInterface":
        return [
            "boundInetAddress0": "spacebound_net_is_bound", "isUp0": "spacebound_net_if_up",
            "isLoopback0": "spacebound_net_if_loopback", "supportsMulticast0": "spacebound_net_if_multicast",
            "isP2P0": "spacebound_net_if_point_to_point", "getMTU0": "spacebound_net_if_mtu",
            "getMacAddr0": "spacebound_net_if_hardware",
        ][name]
    default: return nil
    }
}

private func networkSocketFunction(name: String) -> String? {
    switch name {
    case "isIPv6Available0": return "spacebound_net_ipv6"
    case "socket0": return "spacebound_net_socket"
    case "bind0": return "spacebound_net_bind"
    case "listen": return "spacebound_net_listen"
    case "connect0": return "spacebound_net_connect"
    case "accept": return "spacebound_net_accept"
    case "shutdown": return "spacebound_net_shutdown"
    case "localPort": return "spacebound_net_local_port"
    case "localInetAddress": return "spacebound_net_local_address"
    case "remotePort": return "spacebound_net_remote_port"
    case "remoteInetAddress": return "spacebound_net_remote_address"
    case "getIntOption0": return "spacebound_net_get_option"
    case "setIntOption0": return "spacebound_net_set_option"
    case "poll": return "spacebound_net_poll"
    case "pollConnect": return "spacebound_net_poll_connect"
    case "available": return "spacebound_net_available"
    case "sendOOB": return "spacebound_net_send_urgent"
    case "shouldSetBothIPv4AndIPv6Options0": return "spacebound_net_sets_both_options"
    case "canUseIPv6OptionsWithIPv4LocalAddress0": return "spacebound_net_mixes_options"
    case "joinOrDrop4": return "spacebound_net_group"
    case "joinOrDrop6": return "spacebound_net_group6"
    case "blockOrUnblock4": return "spacebound_net_block"
    case "blockOrUnblock6": return "spacebound_net_block6"
    case "getInterface4": return "spacebound_net_get_interface"
    case "setInterface4": return "spacebound_net_set_interface"
    case "getInterface6": return "spacebound_net_get_interface6"
    case "setInterface6": return "spacebound_net_set_interface6"
    case "discardOOB": return "spacebound_net_discard_oob"
    default: return nil
    }
}

/// `lookupAllHostAddr` also names the Java method that calls the native one.
func isNetworkFunction(owner: String, name: String, descriptor: String) -> Bool {
    name != "lookupAllHostAddr" || !descriptor.contains("LookupPolicy") && owner != "java/net/InetAddressImpl"
}

/// Runtime functions that replace a call only in one of these classes.
func networkCallerFunction(caller: String, owner: String, name: String) -> String? {
    switch (caller, owner, name) {
    // The system properties exist only in the runtime.
    case (_, "java/util/Properties", "getProperty")
        where caller.hasPrefix("sun/net/www/") || caller == "jdk/internal/loader/URLClassPath":
        return "spacebound_property_of"
    // The first call answers the exception instead of its trace.
    case _ where copiesStackTrace(caller: caller, name: name):
        return name == "getStackTrace" ? "spacebound_net_trace_of" : "spacebound_net_copy_trace"
    // Only its number for the thread is of use.
    // A name of a provider for each algorithm. There are no providers.
    case ("sun/security/x509/AlgorithmId", "java/security/Security", "getProviders"):
        return "spacebound_no_providers"
    // Names that are not ASCII count as normal, and compare as they are.
    case (_, "java/text/Normalizer", "isNormalized") where caller.hasPrefix("sun/security/"):
        return "spacebound_is_normalized"
    case (_, "java/text/Normalizer", "normalize") where caller.hasPrefix("sun/security/"):
        return "spacebound_normalized"
    // Only reading a serialized one uses the offset.
    case ("java/util/Random", unsafeOwner, "objectFieldOffset"): return "spacebound_no_offset"
    case ("java/util/Random", "java/lang/Class", "getDeclaredField"): return "spacebound_no_field"
    case ("java/util/concurrent/atomic/Striped64", "java/util/concurrent/ThreadLocalRandom", "current"):
        return "spacebound_thread_probe_ready"
    default: return nil
    }
}

func isNetworkNoOp(owner: String, name: String) -> Bool {
    switch (owner, name) {
    case (inetAddress, "init"), ("java/net/Inet4Address", "init"), ("java/net/Inet6Address", "init"),
        ("java/net/NetworkInterface", "init"), (net, "initIDs"), ("sun/nio/ch/InheritedChannel", "initIDs"),
        ("sun/nio/ch/DatagramChannelImpl", "initIDs"), ("sun/nio/ch/UnixDispatcher", "init"),
        (nativeThread, "init"),
        // Sockets Direct Protocol, by a configuration file of the JDK on Linux.
        ("sun/net/NetHooks", "beforeTcpBind"), ("sun/net/NetHooks", "beforeTcpConnect"):
        return true
    default: return false
    }
}

func networkAnswer(owner: String, name: String) -> Int? {
    switch (owner, name) {
    case (net, "pollinValue"): return 0x01
    case (net, "polloutValue"), (net, "pollconnValue"): return 0x04
    case (net, "pollerrValue"): return 0x08
    case (net, "pollhupValue"): return 0x10
    case (net, "pollnvalValue"): return 0x20
    case (net, "isReusePortAvailable0"), (net, "canIPv6SocketJoinIPv4Group0"): return 1
    case (net, "canJoin6WithIPv4Group0"): return 0
    case (net, "isExclusiveBindAvailable"): return -1
    case (net, "shouldShutdownWriteBeforeClose0"): return 0
    case (nativeThread, "supportPendingSignals0"): return 0
    // The defaults of the JDK's security properties, in seconds.
    case ("sun/net/InetAddressCachePolicy", "get"): return 30
    case ("sun/net/InetAddressCachePolicy", "getNegative"): return 10
    case ("sun/net/InetAddressCachePolicy", "getStale"): return 0
    // Nothing is logged; see `networkFunction`.
    case (logger, "getLogger"): return 0
    case ("sun/net/www/http/HttpCapture", "getCapture"): return 0
    // Only a permission for a security manager.
    case ("sun/net/www/protocol/http/HttpURLConnection", "URLtoSocketPermission"): return 0
    // Kerberos is not set up.
    case ("sun/net/www/protocol/http/NegotiateAuthentication", "isSupported"): return 0
    // The proxies in the settings of the desktop, which are off by default.
    case ("sun/net/spi/DefaultProxySelector", "init"): return 0
    case ("sun/net/PortConfig", "getLower0"): return 49152
    case ("sun/net/PortConfig", "getUpper0"): return 65535
    default: return nil
    }
}

/// Parts of the network classes that abort if reached.
func isUnimplementedNetworkCall(owner: String, name: String) -> Bool {
    switch owner {
    // PlatformLogger compiles against the JDK's System.Logger backend.
    case logger: return false
    default: return false
    }
}

func isUnimplementedNetworkClass(caller: String, name: String) -> Bool {
    if caller.hasPrefix("sun/security/x509/") || caller.hasPrefix("sun/security/pkcs/") {
        return [
            // Certificates are only read.
            "java/text/SimpleDateFormat", "sun/security/pkcs/SigningCertificateInfo",
        ].contains(name)
    }
    // Cookies are the business of the program that asks for them.
    if ["java/net/HttpCookie", "java/net/Cookie", "java/net/InMemoryCookieStore"].contains(where: caller.hasPrefix) {
        return false
    }
    guard ["java/net/", "sun/net/", "sun/nio/ch/", "javax/net/"].contains(where: caller.hasPrefix) else {
        return false
    }
    // It has one in a field.
    if caller == "sun/nio/ch/UnixDomainSockets", name == "java/net/NetPermission" { return false }
    // The permissions themselves, for a program or RMI that makes some.
    if caller.hasPrefix("java/net/SocketPermission") || caller.hasPrefix("java/net/NetPermission") { return false }
    return [
        // There is no security manager to ask for permission.
        "java/lang/SecurityManager", "java/lang/RuntimePermission", "java/net/NetPermission",
        "java/net/SocketPermission", "java/security/Permission", "sun/security/util/SecurityConstants",
        // Authentication by NTLM and Kerberos.
        "sun/net/www/protocol/http/NTLMAuthenticationProxy",
        "sun/net/www/protocol/http/NegotiateAuthentication",
        // Writes all traffic to a file that a property names.
        "sun/net/www/http/HttpCapture", "sun/net/www/http/HttpCaptureInputStream",
        "sun/net/www/http/HttpCaptureOutputStream", "java/net/URLPermission",
        // Waits for virtual threads.
        "sun/nio/ch/Poller",
    ].contains(name)
}

/// Constants of classes that are not in the image.
func networkConstant(owner: String, name: String) -> String? {
    switch (owner, name) {
    // Servers that offer it get no answer to that.
    case ("sun/net/www/protocol/http/NTLMAuthenticationProxy", "supported"),
        ("sun/net/www/protocol/http/NTLMAuthenticationProxy", "supportsTransparentAuth"): return "0"
    default: return nil
    }
}

/// Permissions that classes of the JDK make in their initializers.
func isIgnoredPermission(caller: String, name: String) -> Bool {
    (name == "java/lang/RuntimePermission"
        && (caller == inetAddress || caller.hasPrefix("java/net/spi/")))
        || caller == "sun/security/util/SecurityConstants"
}

/// The runtime has a small version of these for builds without the JDK's
/// classes.
public func isRuntimeSocket(_ owner: String) -> Bool {
    ["java/net/ServerSocket", "java/net/Socket", "java/net/InetSocketAddress"].contains(owner)
}

extension ModuleGen {
    /// Tells the runtime how to read and make addresses, for the native
    /// methods that look up hosts and name the ends of a connection. See
    /// `addressMethods`.
    mutating func emitAddressAdoption(meta: String) {
        guard classFile.thisClass == inetAddress else { return }
        var arguments = ["ptr @\(meta)"]
        for method in addressMethods {
            guard let function = adoptedMethod(method) else { return }
            arguments.append("ptr @\(function)")
        }
        arguments.append("ptr @\(adoptedClass("java/net/Inet6Address"))")
        arguments.append("ptr @\(mangleField(className: inetAddress, name: builtInResolver, descriptor: resolver))")
        let end = socketAddressConstructor.className
        if let function = adoptedMethod(socketAddressConstructor),
            let layout = try? instanceLayout(
                of: end, hierarchy: context.hierarchy,
                context: MethodContext(className: inetAddress, methodName: "<clinit>", descriptor: "()V"))
        {
            arguments += ["ptr @\(function)", "ptr @\(adoptedClass(end))", "i64 \(layout.size)"]
        } else {
            arguments += ["ptr null", "ptr null", "i64 0"]
        }
        emit("  call void @spacebound_adopt_addresses(\(arguments.joined(separator: ", ")))")
    }

    /// The declarations behind `emitAddressAdoption`.
    mutating func declareAdoptedAddresses(fieldGlobals: inout [String: String]) {
        guard classFile.thisClass == inetAddress else { return }
        declares.insert("declare void @spacebound_adopt_addresses(ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, i64)")
        for method in addressMethods + [socketAddressConstructor] where method.className != inetAddress {
            guard let function = adoptedMethod(method), let parsed = try? parseMethodDescriptor(method.descriptor)
            else { continue }
            declares.insert(llvmDeclare(
                mangled: function, returns: parsed.returns, params: parsed.parameters, isStatic: false))
            let meta = adoptedClass(method.className)
            fieldGlobals[meta] = "@\(meta) = external global %spacebound_class_t"
        }
    }

    private func adoptedMethod(_ method: MethodRef) -> String? {
        guard context.compiledMethods?.contains(method) ?? true, context.hierarchy.isLoaded(method.className)
        else { return nil }
        return mangleMethod(className: method.className, name: method.name, descriptor: method.descriptor)
    }

    private func adoptedClass(_ name: String) -> String { mangleClassMeta(className: name) }
}

extension MethodEmitter {
    /// `URL.lookupViaProviders`. There are no providers, and what comes after it
    /// would look for the class of a handler by name.
    mutating func emitURLHandler(depth: inout Int, offset: Int) throws {
        let protocolName = try popRefSlot(depth: &depth)
        // Only a program that can make such a URL has them.
        let handlers = urlHandlers.filter { context.compiledMethods?.contains($0) ?? true }
        declares.insert("declare i32 @spacebound_url_protocol(ptr, i32)")
        let which = fresh("%up")
        emit("  \(which) = call i32 @spacebound_url_protocol(ptr \(protocolName), i32 \(handlers.count))")
        let done = fresh("%UrlDone")
        pushPtr("null", depth: &depth)
        for (index, handler) in handlers.enumerated() {
            let matches = fresh("%up")
            let make = fresh("%UrlMake")
            let next = fresh("%UrlNext")
            emit("  \(matches) = icmp eq i32 \(which), \(index + 1)")
            emit("  br i1 \(matches), label \(make), label \(next)")
            emit("\(make.dropFirst()):")
            let object = try emitJavaNew(handler, [], offset: offset)
            depth -= 1
            pushPtr(object, depth: &depth)
            emit("  br label \(done)")
            emit("\(next.dropFirst()):")
        }
        emit("  br label \(done)")
        emit("\(done.dropFirst()):")
        emitPendingCheck(at: offset)
    }
}
