import Foundation

/// Render a javap-like dump (`-v -p -c` flavor): header, constant pool,
/// fields, and methods with disassembled code and exception tables.
public func dump(_ classFile: ClassFile, source: String) -> String {
    var renderer = DumpRenderer(classFile: classFile, source: source)
    return renderer.render()
}

private struct DumpRenderer {
    let classFile: ClassFile
    let source: String
    var lines: [String] = []

    mutating func render() -> String {
        emit("Classfile \(source)")
        if let compiled = sourceFile {
            emit("  Compiled from \"\(compiled)\"")
        }
        emit(fullClassDecl())
        emit("  minor version: \(classFile.minorVersion)")
        emit("  major version: \(classFile.majorVersion)")
        emit("  flags: (\(hex(classFile.accessFlags))) \(flagList(classFile.accessFlags, kind: .class_))")
        emitConstantPool()
        emit("{")
        for field in classFile.fields {
            emitField(field)
        }
        for method in classFile.methods {
            emitMethod(method)
        }
        emit("}")
        return lines.joined(separator: "\n") + "\n"
    }

    var sourceFile: String? {
        // SourceFile attribute payload is a u16 index into the pool.
        for attribute in classFile.attributes where attribute.name == "SourceFile" {
            let bytes = [UInt8](attribute.data)
            if bytes.count == 2,
                let name = try? classFile.pool.utf8(
                    at: (Int(bytes[0]) << 8) | Int(bytes[1]), source: source)
            {
                return name
            }
        }
        return nil
    }

    mutating func emit(_ line: String) {
        lines.append(line)
    }

    // MARK: - Declarations

    enum FlagKind { case class_, field, method }

    func flagList(_ flags: UInt16, kind: FlagKind) -> String {
        var names: [String] = []
        func has(_ mask: UInt16) -> Bool { flags & mask != 0 }
        if has(0x0001) { names.append("ACC_PUBLIC") }
        if has(0x0002) { names.append("ACC_PRIVATE") }
        if has(0x0004) { names.append("ACC_PROTECTED") }
        if has(0x0008) { names.append("ACC_STATIC") }
        if has(0x0010) { names.append(kind == .class_ ? "ACC_FINAL" : "ACC_FINAL") }
        if kind == .class_ {
            if has(0x0020) { names.append("ACC_SUPER") }
        } else if has(0x0020) { names.append("ACC_SYNCHRONIZED") }
        if kind == .method, has(0x0040) { names.append("ACC_BRIDGE") }
        if kind != .method, has(0x0040) { names.append("ACC_VOLATILE") }
        if kind == .method, has(0x0080) { names.append("ACC_VARARGS") }
        if kind != .method, has(0x0080) { names.append("ACC_TRANSIENT") }
        if has(0x0100) { names.append(kind == .class_ ? "ACC_INTERFACE" : "ACC_NATIVE") }
        if has(0x0200) { names.append(kind == .class_ ? "ACC_ABSTRACT" : "ACC_INTERFACE") }
        if has(0x0400) { names.append(kind == .class_ ? "ACC_SYNTHETIC" : "ACC_ABSTRACT") }
        if has(0x0800) { names.append(kind == .class_ ? "ACC_ANNOTATION" : "ACC_STRICT") }
        if has(0x1000) { names.append(kind == .class_ ? "ACC_ENUM" : "ACC_SYNTHETIC") }
        if has(0x2000) { names.append("ACC_ANNOTATION") }
        if has(0x4000) { names.append("ACC_ENUM") }
        return names.joined(separator: ", ")
    }

    func hex(_ value: UInt16) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        return "0x" + String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }

    func dotted(_ binary: String) -> String {
        binary.replacingOccurrences(of: "/", with: ".")
    }

    func javaModifiers(_ flags: UInt16, kind: FlagKind) -> String {
        var mods: [String] = []
        if flags & 0x0001 != 0 { mods.append("public") }
        if flags & 0x0002 != 0 { mods.append("private") }
        if flags & 0x0004 != 0 { mods.append("protected") }
        if flags & 0x0008 != 0 { mods.append("static") }
        if flags & 0x0010 != 0 { mods.append("final") }
        if kind == .method, flags & 0x0020 != 0 { mods.append("synchronized") }
        if kind == .method, flags & 0x0100 != 0 { mods.append("native") }
        if kind == .method, flags & 0x0800 != 0 { mods.append("strictfp") }
        if kind == .class_ {
            if flags & 0x0200 != 0, flags & 0x0400 == 0 { mods.append("abstract") }
        } else if flags & 0x0400 != 0 { mods.append("abstract") }
        if kind == .field, flags & 0x0040 != 0 { mods.append("volatile") }
        if kind == .field, flags & 0x0080 != 0 { mods.append("transient") }
        return mods.isEmpty ? "" : mods.joined(separator: " ") + " "
    }

    func classKind() -> String {
        let f = classFile.accessFlags
        if f & 0x2000 != 0 { return "@interface" }
        if f & 0x4000 != 0 { return "enum" }
        if f & 0x0200 != 0 { return "interface" }
        return "class"
    }

    func fullClassDecl() -> String {
        "\(javaModifiers(classFile.accessFlags, kind: .class_))\(classKind()) \(dotted(classFile.thisClass))\(extendsClause())\(implementsClause())"
    }

    func extendsClause() -> String {
        guard let superClass = classFile.superClass,
            superClass != "java/lang/Object",
            superClass != "java/lang/Enum" || classFile.accessFlags & 0x4000 == 0,
            classFile.accessFlags & 0x0200 == 0
        else { return "" }
        return " extends \(dotted(superClass))"
    }

    func implementsClause() -> String {
        if classFile.interfaces.isEmpty { return "" }
        let keyword = classFile.accessFlags & 0x0200 != 0 ? " extends " : " implements "
        return keyword + classFile.interfaces.map(dotted).joined(separator: ", ")
    }

    // MARK: - Constant pool

    mutating func emitConstantPool() {
        emit("Constant pool:")
        for (index, entry) in classFile.pool.allEntries(source: source) {
            emit("   #\(index) = \(poolLine(entry))")
        }
    }

    func poolLine(_ entry: ConstantPoolEntry) -> String {
        switch entry {
        case .utf8(let value):
            return "Utf8 \(escape(value))"
        case .integer(let value):
            return "Integer \(value)"
        case .float(let value):
            return "Float \(value)f"
        case .long(let value):
            return "Long \(value)l"
        case .double(let value):
            return "Double \(value)d"
        case .class(let nameIndex):
            let name = (try? classFile.pool.utf8(at: nameIndex, source: source)) ?? "#\(nameIndex)"
            return "Class #\(nameIndex) // \(name)"
        case .string(let stringIndex):
            let stringValue = (try? classFile.pool.utf8(at: stringIndex, source: source)) ?? "#\(stringIndex)"
            return "String #\(stringIndex) // \(escape(stringValue))"
        case .fieldref(let c, let n):
            return "Fieldref \(c).#\(n) // \(resolve(memberRef(classIndex: c, nameAndTypeIndex: n, kind: "Field")))"
        case .methodref(let c, let n):
            return "Methodref \(c).#\(n) // \(resolve(memberRef(classIndex: c, nameAndTypeIndex: n, kind: "Method")))"
        case .interfaceMethodref(let c, let n):
            return "InterfaceMethodref \(c).#\(n) // \(resolve(memberRef(classIndex: c, nameAndTypeIndex: n, kind: "InterfaceMethod")))"
        case .nameAndType(let n, let d):
            let name = (try? classFile.pool.utf8(at: n, source: source)) ?? "#\(n)"
            let desc = (try? classFile.pool.utf8(at: d, source: source)) ?? "#\(d)"
            return "NameAndType #\(n):#\(d) // \"\(name)\":\(desc)"
        case .methodHandle(let kind, let ref):
            return "MethodHandle \(kind):#\(ref) // \(resolve(handleDescription(kind: kind, referenceIndex: ref)))"
        case .methodType(let d):
            let descriptor = (try? classFile.pool.utf8(at: d, source: source)) ?? "#\(d)"
            return "MethodType #\(d) // \(descriptor)"
        case .dynamic(let b, let n):
            return "Dynamic #\(b):#\(n) // \(resolve(dynamicDescription(bootstrapIndex: b, nameAndTypeIndex: n)))"
        case .invokeDynamic(let b, let n):
            return "InvokeDynamic #\(b):#\(n) // \(resolve(dynamicDescription(bootstrapIndex: b, nameAndTypeIndex: n)))"
        case .module(let n):
            let moduleName = (try? classFile.pool.utf8(at: n, source: source)) ?? "#\(n)"
            return "Module #\(n) // \(moduleName)"
        case .package(let n):
            let packageName = (try? classFile.pool.utf8(at: n, source: source)) ?? "#\(n)"
            return "Package #\(n) // \(packageName)"
        }
    }

    func resolve(_ value: () throws -> String) -> String {
        (try? value()) ?? "<unresolvable>"
    }

    func resolve(_ value: String) -> String {
        value
    }

    func memberRef(classIndex: Int, nameAndTypeIndex: Int, kind: String) -> () throws -> String {
        {
            let owner = try self.classFile.pool.className(at: classIndex, source: self.source)
            let (name, descriptor) = try self.classFile.pool.nameAndType(at: nameAndTypeIndex, source: self.source)
            return "\(kind) \(owner).\"\(name)\":\(descriptor)"
        }
    }

    func handleDescription(kind: UInt8, referenceIndex: Int) -> () throws -> String {
        {
            let names = [
                1: "REF_getField", 2: "REF_getStatic", 3: "REF_putField", 4: "REF_putStatic",
                5: "REF_invokeVirtual", 6: "REF_invokeStatic", 7: "REF_invokeSpecial",
                8: "REF_newInvokeSpecial", 9: "REF_invokeInterface",
            ]
            let kindName = names[Int(kind)] ?? "REF_\(kind)"
            let target: String
            let entry = try self.classFile.pool.entry(at: referenceIndex, source: self.source)
            switch entry {
            case .fieldref(let c, let n):
                target = try self.memberRef(classIndex: c, nameAndTypeIndex: n, kind: "Field")()
            case .methodref(let c, let n):
                target = try self.memberRef(classIndex: c, nameAndTypeIndex: n, kind: "Method")()
            case .interfaceMethodref(let c, let n):
                target = try self.memberRef(classIndex: c, nameAndTypeIndex: n, kind: "InterfaceMethod")()
            default:
                target = "#\(referenceIndex)"
            }
            return "\(kindName) \(target)"
        }
    }

    func dynamicDescription(bootstrapIndex: Int, nameAndTypeIndex: Int) -> () throws -> String {
        {
            let (name, descriptor) = try self.classFile.pool.nameAndType(at: nameAndTypeIndex, source: self.source)
            return "#\(bootstrapIndex):\(name):\(descriptor)"
        }
    }

    // MARK: - Members

    mutating func emitField(_ field: FieldInfo) {
        emit("  \(javaModifiers(field.accessFlags, kind: .field))\(formatFieldType(field.descriptor)) \(field.name);")
        emit("    descriptor: \(field.descriptor)")
        emit("    flags: (\(hex(field.accessFlags))) \(flagList(field.accessFlags, kind: .field))")
        if let constant = constantValue(field) {
            emit("    Constant value: \(constant)")
        }
    }

    func constantValue(_ field: FieldInfo) -> String? {
        for attribute in field.attributes where attribute.name == "ConstantValue" {
            let bytes = [UInt8](attribute.data)
            guard bytes.count == 2 else { return nil }
            let index = (Int(bytes[0]) << 8) | Int(bytes[1])
            return (try? constantString(at: index)) ?? nil
        }
        return nil
    }

    mutating func emitMethod(_ method: MethodInfo) {
        if method.name == "<init>" || method.name == "<clinit>" {
            emit("  \(javaModifiers(method.accessFlags, kind: .method))\(dotted(classFile.thisClass).split(separator: ".").last.map(String.init) ?? dotted(classFile.thisClass))\(formatMethodDescriptor(method.descriptor, name: nil));")
        } else {
            emit("  \(javaModifiers(method.accessFlags, kind: .method))\(formatMethodDescriptor(method.descriptor, name: method.name));")
        }
        emit("    descriptor: \(method.descriptor)")
        emit("    flags: (\(hex(method.accessFlags))) \(flagList(method.accessFlags, kind: .method))")
        if let code = method.code {
            emit("    Code:")
            emit("      stack=\(code.maxStack), locals=\(code.maxLocals), args_size=\(argsSize(method))")
            for instruction in code.instructions {
                emitInstruction(instruction)
            }
            if !code.exceptionTable.isEmpty {
                emit("      Exception table:")
                emit("         from    to  target type")
                for handler in code.exceptionTable {
                    let type = handler.catchType.map { "Class \($0)" } ?? "any"
                    emit(String(format: "         %-6d  %-4d  %-6d %@", handler.startPC, handler.endPC, handler.handlerPC, type))
                }
            }
        }
    }

    func argsSize(_ method: MethodInfo) -> Int {
        var size = method.accessFlags & 0x0008 != 0 ? 0 : 1
        var chars = Array(method.descriptor.dropFirst())
        while let first = chars.first, first != ")" {
            chars.removeFirst()
            switch first {
            case "B", "C", "F", "I", "S", "Z":
                size += 1
            case "D", "J":
                size += 2
            case "L":
                while let c = chars.first, c != ";" { chars.removeFirst() }
                if !chars.isEmpty { chars.removeFirst() }
                size += 1
            case "[":
                while chars.first == "[" { chars.removeFirst() }
                if chars.first == "L" {
                    while let c = chars.first, c != ";" { chars.removeFirst() }
                }
                if !chars.isEmpty { chars.removeFirst() }
                size += 1
            default:
                break
            }
        }
        return size
    }

    // MARK: - Instructions

    mutating func emitInstruction(_ instruction: Instruction) {
        // javap renders the `wide` prefix as a `_w` mnemonic suffix.
        let head = instruction.wide ? "\(instruction.opcode.mnemonic)_w" : instruction.opcode.mnemonic
        switch instruction.operand {
        case .none:
            emit("      \(instruction.offset): \(head)")
        case .localSlot(let slot):
            emit("      \(instruction.offset): \(head) \(slot)")
        case .constantPool(let index):
            emit("      \(instruction.offset): \(head) #\(index) // \(constantComment(at: index))")
        case .immediate(let value):
            emit("      \(instruction.offset): \(head) \(value)")
        case .increment(let slot, let amount):
            emit("      \(instruction.offset): \(head) \(slot), \(amount)")
        case .branch(let target):
            emit("      \(instruction.offset): \(head) \(target)")
        case .invokeInterface(let index, let count):
            emit("      \(instruction.offset): \(head) #\(index), \(count) // \(memberComment(at: index, kind: "InterfaceMethod"))")
        case .invokeDynamic(let index):
            emit("      \(instruction.offset): \(head) #\(index), 0 // \(dynamicComment(at: index))")
        case .arrayElement(let type):
            emit("      \(instruction.offset): \(head) \(type.mnemonic)")
        case .multiArray(let index, let dimensions):
            let desc = (try? classFile.pool.className(at: index, source: source)) ?? "#\(index)"
            emit("      \(instruction.offset): \(head) #\(index), \(dimensions) // class \(desc)")
        case .tableSwitch(let defaultTarget, let low, let high, let targets):
            emit("      \(instruction.offset): \(head)  { // \(low) to \(high)")
            for (value, target) in zip(low ... high, targets) {
                emit("              \(value): \(target)")
            }
            emit("           default: \(defaultTarget)")
            emit("      }")
        case .lookupSwitch(let defaultTarget, let pairs):
            emit("      \(instruction.offset): \(head)  { // \(pairs.count)")
            for pair in pairs {
                emit("              \(pair.match): \(pair.target)")
            }
            emit("           default: \(defaultTarget)")
            emit("      }")
        }
    }

    func constantComment(at index: Int) -> String {
        guard let entry = try? classFile.pool.entry(at: index, source: source) else {
            return "#\(index)"
        }
        switch entry {
        case .string(let stringIndex):
            return "String \((try? classFile.pool.utf8(at: stringIndex, source: source)).map(escape) ?? "#\(stringIndex)")"
        case .class(let nameIndex):
            return "class \((try? classFile.pool.utf8(at: nameIndex, source: source)) ?? "#\(nameIndex)")"
        case .integer(let value):
            return "int \(value)"
        case .float(let value):
            return "float \(value)f"
        case .long(let value):
            return "long \(value)l"
        case .double(let value):
            return "double \(value)d"
        case .methodType(let d):
            return "MethodType \((try? classFile.pool.utf8(at: d, source: source)) ?? "#\(d)")"
        case .methodHandle(let kind, let ref):
            return (try? handleDescription(kind: kind, referenceIndex: ref)()) ?? "MethodHandle \(kind):#\(ref)"
        default:
            return memberComment(at: index, kind: nil)
        }
    }

    func memberComment(at index: Int, kind: String?) -> String {
        guard let entry = try? classFile.pool.entry(at: index, source: source) else {
            return "#\(index)"
        }
        switch entry {
        case .fieldref(let c, let n):
            return (try? memberRef(classIndex: c, nameAndTypeIndex: n, kind: kind ?? "Field")()) ?? "#\(index)"
        case .methodref(let c, let n):
            return (try? memberRef(classIndex: c, nameAndTypeIndex: n, kind: kind ?? "Method")()) ?? "#\(index)"
        case .interfaceMethodref(let c, let n):
            return (try? memberRef(classIndex: c, nameAndTypeIndex: n, kind: kind ?? "InterfaceMethod")()) ?? "#\(index)"
        default:
            return "#\(index)"
        }
    }

    func dynamicComment(at index: Int) -> String {
        guard let entry = try? classFile.pool.entry(at: index, source: source) else {
            return "#\(index)"
        }
        if case .invokeDynamic(let b, let n) = entry {
            return "InvokeDynamic \((try? dynamicDescription(bootstrapIndex: b, nameAndTypeIndex: n)()) ?? "#\(b):#\(n)")"
        }
        return "#\(index)"
    }

    func constantString(at index: Int) throws -> String {
        let entry = try classFile.pool.entry(at: index, source: source)
        switch entry {
        case .string(let stringIndex):
            let value = try classFile.pool.utf8(at: stringIndex, source: source)
            return "String \(escape(value))"
        case .integer(let value): return "int \(value)"
        case .float(let value): return "float \(value)f"
        case .long(let value): return "long \(value)l"
        case .double(let value): return "double \(value)d"
        default: throw ClassFileError(source: source, offset: nil, message: "bad ConstantValue #\(index)")
        }
    }

    // MARK: - Descriptors

    func formatFieldType(_ descriptor: String) -> String {
        var parser = DescriptorParser(descriptor)
        return parser.fieldType()
    }

    func formatMethodDescriptor(_ descriptor: String, name: String?) -> String {
        var parser = DescriptorParser(descriptor)
        let params = parser.methodParams()
        let ret = parser.fieldType()
        let paramsList = params.joined(separator: ", ")
        if let name {
            return "\(ret) \(name)(\(paramsList))"
        }
        return "(\(paramsList))"
    }

    func escape(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    out += "\\u{\(String(scalar.value, radix: 16))}"
                } else {
                    out.append(Character(scalar))
                }
            }
        }
        out += "\""
        return out
    }
}

private struct DescriptorParser {
    var chars: [Character]
    var pos: Int = 0

    init(_ descriptor: String) {
        chars = Array(descriptor)
    }

    mutating func fieldType() -> String {
        guard pos < chars.count else { return "?" }
        let c = chars[pos]
        pos += 1
        switch c {
        case "B": return "byte"
        case "C": return "char"
        case "D": return "double"
        case "F": return "float"
        case "I": return "int"
        case "J": return "long"
        case "S": return "short"
        case "Z": return "boolean"
        case "V": return "void"
        case "L":
            var name = ""
            while pos < chars.count, chars[pos] != ";" {
                name.append(chars[pos] == "/" ? "." : chars[pos])
                pos += 1
            }
            if pos < chars.count { pos += 1 }
            return name
        case "[":
            return fieldType() + "[]"
        default:
            return "?"
        }
    }

    mutating func methodParams() -> [String] {
        var params: [String] = []
        guard pos < chars.count, chars[pos] == "(" else { return params }
        pos += 1
        while pos < chars.count, chars[pos] != ")" {
            params.append(fieldType())
        }
        if pos < chars.count { pos += 1 }
        return params
    }
}
