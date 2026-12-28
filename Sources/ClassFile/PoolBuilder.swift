import Foundation

/// The constant pool of a class that Spacebound makes, or adds entries to.
struct PoolBuilder {
    private var entries: [ConstantPoolEntry?] = [nil]
    private var bytes: [Int: [UInt8]] = [:]
    private var texts: [String: Int] = [:]

    init() {}

    init(_ pool: ConstantPool) { (entries, bytes) = pool.contents }

    private mutating func add(_ entry: ConstantPoolEntry) -> Int {
        entries.append(entry)
        return entries.count - 1
    }

    private mutating func add(text: String) -> Int {
        if let index = texts[text] { return index }
        let index = add(.utf8(text))
        bytes[index] = Array(text.utf8)
        texts[text] = index
        return index
    }

    mutating func add(string text: String) -> Int {
        let text = add(text: text)
        return add(.string(stringIndex: text))
    }

    mutating func add(class name: String) -> Int {
        let name = add(text: name)
        return add(.class(nameIndex: name))
    }

    private mutating func add(nameAndType name: String, _ descriptor: String) -> Int {
        let name = add(text: name)
        let descriptor = add(text: descriptor)
        return add(.nameAndType(nameIndex: name, descriptorIndex: descriptor))
    }

    mutating func add(method name: String, _ descriptor: String, owner: Int, isInterface: Bool) -> Int {
        let member = add(nameAndType: name, descriptor)
        return add(
            isInterface
                ? .interfaceMethodref(classIndex: owner, nameAndTypeIndex: member)
                : .methodref(classIndex: owner, nameAndTypeIndex: member))
    }

    mutating func add(field name: String, _ descriptor: String, owner: Int) -> Int {
        let member = add(nameAndType: name, descriptor)
        return add(.fieldref(classIndex: owner, nameAndTypeIndex: member))
    }

    /// The value of a constant, which the compiler copies into its users.
    mutating func constant(of field: FieldInfo, in classFile: ClassFile) throws -> Int? {
        guard let attribute = field.attributes.first(where: { $0.name == "ConstantValue" }), attribute.data.count == 2
        else { return nil }
        let data = [UInt8](attribute.data)
        let index = Int(data[0]) << 8 | Int(data[1])
        switch try classFile.pool.entry(at: index, source: classFile.thisClass) {
        case .string(let text):
            let text = add(text: try classFile.pool.utf8(at: text, source: classFile.thisClass))
            return add(.string(stringIndex: text))
        case let entry:
            let index = add(entry)
            if field.descriptor == "J" || field.descriptor == "D" { entries.append(nil) }
            return index
        }
    }

    /// All entries, to tell two pools apart.
    var text: String { String(describing: entries) }

    func build() -> ConstantPool { ConstantPool(entries: entries, utf8Bytes: bytes) }
}
