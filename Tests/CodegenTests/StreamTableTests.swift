import Foundation
import Testing

@testable import Codegen

@Suite("Stream call table")
struct StreamTableTests {
    private let stream = "java/util/stream/Stream"

    @Test("Supported calls are intrinsics and are not rejected")
    func supported() {
        let calls: [(String, String, String, Bool)] = [
            (stream, "filter", "(Ljava/util/function/Predicate;)Ljava/util/stream/Stream;", false),
            (stream, "toList", "()Ljava/util/List;", false),
            (stream, "of", "([Ljava/lang/Object;)Ljava/util/stream/Stream;", true),
            ("java/util/Arrays", "stream", "([Ljava/lang/Object;)Ljava/util/stream/Stream;", true),
            ("java/util/stream/Collectors", "toSet", "()Ljava/util/stream/Collector;", true),
        ]
        for (owner, name, descriptor, isStatic) in calls {
            #expect(isIntrinsic(
                owner: owner, name: name, descriptor: descriptor, isStatic: isStatic))
        }
        #expect(streamInvokeRejection(
            owner: "java/util/Arrays", name: "stream",
            descriptor: "([Ljava/lang/Object;)Ljava/util/stream/Stream;") == nil)
    }

    @Test("Collection.stream stays a virtual call")
    func collectionStream() {
        let descriptor = "()Ljava/util/stream/Stream;"
        for owner in ["java/util/Collection", "java/util/List", "java/util/ArrayList"] {
            #expect(!isIntrinsic(
                owner: owner, name: "stream", descriptor: descriptor, isStatic: false))
            #expect(streamInvokeRejection(
                owner: owner, name: "stream", descriptor: descriptor) == nil)
        }
        #expect(isReplacedStreamBody(
            className: "java/util/Collection", name: "stream", descriptor: descriptor))
    }

    @Test("Unsupported calls name the method")
    func rejected() {
        let calls = [
            (stream, "count", "()J"),
            (stream, "limit", "(J)Ljava/util/stream/Stream;"),
            ("java/util/stream/IntStream", "range", "(II)Ljava/util/stream/IntStream;"),
            ("java/util/stream/StreamSupport", "intStream",
                "(Ljava/util/Spliterator$OfInt;Z)Ljava/util/stream/IntStream;"),
            ("java/util/List", "parallelStream", "()Ljava/util/stream/Stream;"),
            ("java/util/Arrays", "stream", "([I)Ljava/util/stream/IntStream;"),
        ]
        for (owner, name, descriptor) in calls {
            let dotted = owner.replacingOccurrences(of: "/", with: ".")
            let message = streamInvokeRejection(owner: owner, name: name, descriptor: descriptor)
            #expect(message?.contains("\(dotted).\(name)\(descriptor) is not supported") == true)
        }
    }

    @Test("Application methods that return a stream are left alone")
    func applicationMethods() {
        #expect(streamInvokeRejection(
            owner: "app/Repo", name: "stream", descriptor: "()Ljava/util/stream/Stream;") == nil)
        #expect(streamInvokeRejection(
            owner: "java/util/Arrays", name: "sort", descriptor: "([I)V") == nil)
    }
}
