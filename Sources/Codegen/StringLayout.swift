/// Where compiled code finds the parts of a String: the `string_t` of
/// runtime/strings/strings.c, whose static asserts name the same offsets
/// (CodegenTests checks that they agree).
enum StringLayout {
    /// `int32_t length_`: the Java length in UTF-16 units.
    static let lengthOffset = 8
    /// `uint8_t coder_`: `latin1` (a byte per unit) or `utf16` (two).
    static let coderOffset = 12
    /// `char value_[]`: the units, then a zero unit.
    static let valueOffset = 20
    static let latin1 = 0
    static let utf16 = 1
}
