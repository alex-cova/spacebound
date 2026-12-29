import Analysis
import Foundation
import BuildSupport

// The C functions of a library for Swift: one for each exported member, and if
// Swift can have objects, some that work for any of them. `sb_library.h` has
// what they call.

private struct CNames {
    var module: String
    var buffer: String { module + "_buffer" }
    var error: String { module + "_error" }
    var object: String { module + "_object" }

    func parameters(_ type: ExportedType, _ name: String) -> [String] {
        switch type {
        case .string: ["const uint8_t *\(name)", "int64_t \(name)_length"]
        case .numbers(let element): ["const \(element == .byte ? "uint8_t" : element.c) *\(name)", "int64_t \(name)_length"]
        case .box, .array, .object: ["\(object) *\(name)"]
        default: ["\(type.c) \(name)"]
        }
    }

    func result(_ type: ExportedType?) -> String {
        guard let type else { return "void " }
        return type.isPrimitive ? type.c + " " : type.isReference ? object + " *" : buffer + " "
    }
}

/// The declaration of the function for a member, without the semicolon.
private func declaration(_ method: ExportedMethod, names: CNames) -> String {
    var parameters = method.takesObject ? ["\(names.object) *self"] : []
    for (index, parameter) in method.parameters.enumerated() {
        parameters += names.parameters(parameter.type, "arg\(index)")
    }
    parameters.append("\(names.error) *error")
    return "\(names.module)_EXPORT \(names.result(method.returns))\(method.cName)(\(parameters.joined(separator: ", ")))"
}

/// What works for any object: a comment, the declaration, and the call of the
/// runtime that it is.
private func objectFunctions(_ names: CNames) -> [(comment: String, declaration: String, body: String)] {
    let (module, object, buffer, error) = (names.module, names.object, names.buffer, names.error)
    let given = "(spacebound_library_error_t *)error"
    func returnsBuffer(_ call: String) -> String {
        "\(buffer) result = {0, 0}; result.data = \(call); return result;"
    }
    let functions: [(comment: String, declaration: String, body: String)] = [
        (
            "Gives a reference back. The object lives on while Java or another one refers to it.",
            "void \(module)_release(\(object) *reference)", "spacebound_library_release(reference);"
        ),
        (
            "A reference of its own to the same object if it is of this type, and if not NULL. Any object is of type -1.",
            "\(object) *\(module)_cast(\(object) *reference, int32_t type)",
            "return spacebound_library_cast(start, reference, type);"
        ),
        (
            "Whether both are the same object.", "bool \(module)_same(\(object) *a, \(object) *b)",
            "return spacebound_library_same(start, a, b);"
        ),
        (
            "The name of the object's class.", "\(buffer) \(module)_class_name(\(object) *reference)",
            returnsBuffer("spacebound_library_class_name(start, reference, &result.length)")
        ),
        (
            "A String.", "\(object) *\(module)_new_string(const uint8_t *text, int64_t length, \(error) *error)",
            "return spacebound_library_new_string(start, text, length, \(given));"
        ),
        (
            "The text of a String. `data` is NULL for other objects.", "\(buffer) \(module)_string(\(object) *reference)",
            returnsBuffer("spacebound_library_string_text(start, reference, &result.length)")
        ),
        (
            "An Integer for the kind 'I', and so on with the letters of Java's descriptors. Of a float and a double, `bits` has the bits.",
            "\(object) *\(module)_box(char kind, int64_t bits)", "return spacebound_library_box(start, kind, bits);"
        ),
        (
            "The kind of an Integer and so on, whose number goes to `bits`. 0 for other objects.",
            "char \(module)_unbox(\(object) *reference, int64_t *bits)",
            "return spacebound_library_unbox(start, reference, bits);"
        ),
        (
            "An array of numbers of this kind.",
            "\(object) *\(module)_new_numbers(char kind, const void *numbers, int64_t length, \(error) *error)",
            "return spacebound_library_new_numbers(start, kind, numbers, length, \(given));"
        ),
        (
            "The numbers of such an array, with the length in bytes. `data` is NULL for other objects.",
            "\(buffer) \(module)_numbers(\(object) *reference, char kind)",
            returnsBuffer("spacebound_library_array_numbers(start, reference, kind, &result.length)")
        ),
        (
            "An array of objects of the class that the descriptor names, as in \"[Ljava/lang/Object;\".",
            "\(object) *\(module)_new_array(const char *descriptor, \(object) *const *elements, int64_t length, \(error) *error)",
            "return spacebound_library_new_array(start, descriptor, (void *const *)elements, length, \(given));"
        ),
        (
            "References to the elements of such an array, each to be released, and the memory to be freed. NULL for other objects.",
            "\(object) **\(module)_elements(\(object) *reference, int64_t *length)",
            "return (\(object) **)spacebound_library_elements(start, reference, length);"
        ),
    ]
    return functions.map { entry in
        var declaration = entry.declaration
        if !declaration.hasPrefix("\(module)_EXPORT ") {
            declaration = "\(module)_EXPORT " + declaration
        }
        return (entry.comment, declaration, entry.body)
    }
}

public func cHeader(_ api: ExportedAPI, module: String) -> String {
    let names = CNames(module: module)
    var lines = """
        // \(SwiftPackageLayout.mark)
        //
        // One function for each exported member of a Java class. Any thread can call
        // them. A text is valid UTF-8 without a zero at its end. A length of -1 stands
        // for null. That of an array is how many elements it has.
        #ifndef \(module)_h
        #define \(module)_h

        #include <stdbool.h>
        #include <stdint.h>

        #if defined(__GNUC__) || defined(__clang__)
        #define \(module)_EXPORT __attribute__((visibility("default")))
        #else
        #define \(module)_EXPORT
        #endif

        #ifdef __cplusplus
        extern "C" {
        #endif

        // A copy for the caller, who frees `data` with free(). It is NULL for null. The
        // length is in bytes.
        typedef struct {
            uint8_t *data;
            int64_t length;
        } \(names.buffer);

        // A reference to a Java object, which keeps it alive. NULL stands for null.
        // Whoever gets one from a function here releases it once.
        typedef struct {
            int32_t type; // one of the numbers below, that of the class or of a superclass, or -1
            // The rest is the library's own.
        } \(names.object);

        // What the method threw. If it threw nothing, `classes.data` is NULL. `classes`
        // has the name of the exception's class and those of its superclasses, one per
        // line. The caller frees all three, and releases the object, which can be NULL
        // here. A function takes NULL in place of an error.
        typedef struct {
            \(names.buffer) classes;
            \(names.buffer) message;
            \(names.buffer) trace;
            \(names.object) *object;
        } \(names.error);

        """.components(separatedBy: "\n")
    if api.hasObjects {
        let types = api.typeNames.enumerated().compactMap { number, name in
            api.find(name).map { "    \(module)_type_\($0.path.joined(separator: "_")) = \(number)," }
        }
        if !types.isEmpty { lines += ["enum {"] + types + ["};", ""] }
        for function in objectFunctions(names) { lines += ["// \(function.comment)", function.declaration + ";", ""] }
    }
    if api.hasCallbacks {
        lines += [
            "// A Swift closure used as a Java functional interface. Each argument is a",
            "// reference owned by the callback, which releases it; the result is owned",
            "// by the runtime. Returning NULL with an exception pending throws it in Java.",
            "typedef \(names.object) *(*\(module)_callback_fn)(void *context, const char *name, const char *descriptor, \(names.object) **arguments, int64_t count);",
            "typedef void (*\(module)_callback_release_fn)(void *context);",
            "// A Java proxy implementing the interface, whose methods call `function`.",
            "\(module)_EXPORT \(names.object) *\(module)_callback_new(const char *interface_name, void *context, \(module)_callback_fn function, \(module)_callback_release_fn release, \(names.error) *error);",
            "// A new reference to the same object, for returning from a callback.",
            "\(module)_EXPORT \(names.object) *\(module)_retain(\(names.object) *reference);",
            "// Throw a RuntimeException from a callback after it returns NULL.",
            "\(module)_EXPORT void \(module)_throw(const uint8_t *message, int64_t length);",
            "",
        ]
    }
    for method in api.methods { lines += ["// \(method.signature)", declaration(method, names: names) + ";", ""] }
    lines += """
        #ifdef __cplusplus
        }
        #endif

        #endif

        """.components(separatedBy: "\n")
    return lines.joined(separator: "\n")
}

/// The names of all functions in the header.
public func cFunctionNames(_ api: ExportedAPI, module: String) -> [String] {
    let objects = api.hasObjects ? objectFunctions(CNames(module: module)) : []
    let objectNames = objects.map { function in
        String(function.declaration.prefix { $0 != "(" }.reversed().prefix { $0 != "*" && $0 != " " }.reversed())
    }
    let callbackNames = api.hasCallbacks
        ? ["\(module)_callback_new", "\(module)_retain", "\(module)_throw"] : []
    return objectNames + callbackNames + api.methods.map(\.cName)
}

/// The functions of the header. `setup` are the lines that set the runtime
/// up, and `guardOf` gives the initializer of a class that has one.
public func exportedFunctions(
    _ api: ExportedAPI, module: String, setup: [String], guardOf: (MethodRef) -> String?,
    symbolOf: (MethodRef) -> String
) -> [String] {
    let names = CNames(module: module)
    // The declarations come with the header's types, so that a mistake here is
    // an error of the C compiler.
    var lines = ["#include <string.h>", "#include <stdlib.h>"] + cHeader(api, module: module).components(separatedBy: "\n")
    lines.append("_Static_assert(sizeof(\(names.error)) == sizeof(spacebound_library_error_t), \"layout\");")
    if api.hasObjects {
        lines.append("static const char *const types[] = {")
        lines += api.typeNames.map { "    \"\(cEscape($0))\"," } + ["    0", "};"]
    }
    lines += ["static void start(void) {", "    spacebound_library_start();"]
    if api.hasObjects {
        lines.append("    spacebound_library_set_types(types, sizeof(types) / sizeof(types[0]) - 1);")
    }
    lines += setup + ["    spacebound_library_started();", "}"]
    if api.hasObjects {
        for function in objectFunctions(names) { lines.append("\(function.declaration) { \(function.body) }") }
    }
    if api.hasCallbacks {
        lines += [
            "\(module)_EXPORT \(names.object) *\(module)_callback_new(const char *interface_name, void *context, \(module)_callback_fn function, \(module)_callback_release_fn release, \(names.error) *error) {",
            "    \(names.object) *result = NULL;",
            "    spacebound_library_enter(start, __builtin_frame_address(0));",
            "    if (!spacebound_pending) {",
            "        void *proxy = spacebound_library_new_callback(interface_name, context, (spacebound_native_callback_t)function, (spacebound_native_release_t)release);",
            "        if (!spacebound_pending && proxy) result = spacebound_library_reference(proxy);",
            "    }",
            "    spacebound_library_leave((spacebound_library_error_t *)error);",
            "    return result;",
            "}",
            "\(module)_EXPORT \(names.object) *\(module)_retain(\(names.object) *reference) {",
            "    if (!reference) return NULL;",
            "    return spacebound_library_reference(spacebound_library_object(reference));",
            "}",
            "\(module)_EXPORT void \(module)_throw(const uint8_t *message, int64_t length) {",
            "    char *copy = malloc((size_t)(length < 0 ? 0 : length) + 1);",
            "    if (!copy) return;",
            "    if (length > 0 && message) memcpy(copy, message, (size_t)length);",
            "    copy[length < 0 ? 0 : length] = 0;",
            "    spacebound_throw_builtin(\"java/lang/RuntimeException\", copy);",
            "    free(copy);",
            "}",
            "",
        ]
    }
    for name in Set(api.methods.map(\.callee).compactMap(guardOf)).sorted() { lines.append("extern void \(name)(void);") }
    var declared = Set<String>()
    for method in api.methods {
        let types = method.parameters.map(\.type)
        let symbol = symbolOf(method.callee)
        let compiled = (method.takesObject ? ["void *"] : []) + types.map(\.compiled)
        // A class and one that inherits from it can have the same static method.
        if declared.insert(symbol).inserted {
            lines.append(
                "extern \(method.returns?.compiled ?? "void") \(symbol)(\(compiled.isEmpty ? "void" : compiled.joined(separator: ", ")));")
        }
        lines.append(declaration(method, names: names) + " {")
        if let returns = method.returns {
            lines.append(
                returns.isPrimitive || returns.isReference
                    ? "    \(names.result(returns))result = 0;" : "    \(names.buffer) result = {0, 0};")
        }
        lines.append("    spacebound_library_enter(start, __builtin_frame_address(0));")
        var arguments = method.takesObject ? ["spacebound_library_object(self)"] : []
        for (index, type) in types.enumerated() {
            let name = "arg\(index)"
            switch type {
            case .string:
                lines.append("    void *object\(index) = spacebound_library_string(\(name), \(name)_length);")
                arguments.append("object\(index)")
            case .numbers(let element):
                lines.append(
                    "    void *object\(index) = spacebound_library_number_array(\(name), '\(element.descriptor)', \(name)_length);")
                arguments.append("object\(index)")
            case .box, .array, .object: arguments.append("spacebound_library_object(\(name))")
            case .float, .double:
                lines.append("    \(type.compiled) bits\(index);")
                lines.append("    memcpy(&bits\(index), &\(name), sizeof(\(name)));")
                arguments.append("bits\(index)")
            default: arguments.append(name)
            }
        }
        if let name = guardOf(method.callee) { lines.append("    if (!spacebound_pending) \(name)();") }
        lines.append("    if (!spacebound_pending) {")
        let call = "\(symbol)(\(arguments.joined(separator: ", ")));"
        if let returns = method.returns {
            lines.append("        \(returns.compiled) made = \(call)")
            let copy = switch returns {
            case .string: "result.data = spacebound_library_text(made, &result.length)"
            case .numbers(let element):
                "result.data = spacebound_library_numbers(made, '\(element.descriptor)', &result.length)"
            case .box, .array, .object: "result = spacebound_library_reference(made)"
            case .float, .double: "memcpy(&result, &made, sizeof(result))"
            // Of the int that compiled code has for a boolean, the JVM keeps this bit.
            case .boolean: "result = made & 1"
            default: "result = (\(returns.c))made"
            }
            lines.append("        if (!spacebound_pending) \(copy);")
        } else {
            lines.append("        \(call)")
        }
        lines.append("    }")
        lines.append("    spacebound_library_leave((spacebound_library_error_t *)error);")
        if method.returns != nil { lines.append("    return result;") }
        lines.append("}")
    }
    return lines
}
