package java.lang;

import java.lang.constant.ConstantDescs;
import java.lang.constant.DynamicConstantDesc;
import java.util.Locale;
import java.util.Optional;

/** Methods of <code>Character</code> that the runtime does not have. See the README of these sources. */
final class CharacterMethods {
    static Optional<DynamicConstantDesc<Character>> describeConstable(Character value) {
        return Optional.of(DynamicConstantDesc.ofNamed(ConstantDescs.BSM_EXPLICIT_CAST, "_",
                ConstantDescs.CD_char, Integer.valueOf((int) value.charValue())));
    }

    static String getName(int point) {
        if (!Character.isValidCodePoint(point)) {
            throw new IllegalArgumentException(String.format("Not a valid Unicode code point: 0x%X", point));
        }
        String name = CharacterName.getInstance().getName(point);
        if (name != null) {
            return name;
        }
        if (Character.getType(point) == Character.UNASSIGNED) {
            return null;
        }
        Character.UnicodeBlock block = Character.UnicodeBlock.of(point);
        if (block != null) {
            return block.toString().replace('_', ' ') + " "
                    + Integer.toHexString(point).toUpperCase(Locale.ROOT);
        }
        return Integer.toHexString(point).toUpperCase(Locale.ROOT);
    }

    static int codePointOf(String name) {
        String upper = name.trim().toUpperCase(Locale.ROOT);
        int point = CharacterName.getInstance().getCodePoint(upper);
        if (point != -1) {
            return point;
        }
        int space = upper.lastIndexOf(' ');
        if (space != -1) {
            try {
                point = Integer.parseInt(upper, space + 1, upper.length(), 16);
                if (Character.isValidCodePoint(point) && upper.equals(getName(point))) {
                    return point;
                }
            } catch (Exception ignored) {
                // Not a generated name.
            }
        }
        throw new IllegalArgumentException("Unrecognized character name :" + upper);
    }

    static boolean isEmoji(int point) {
        return CharacterData.of(point).isEmoji(point);
    }

    static boolean isEmojiPresentation(int point) {
        return CharacterData.of(point).isEmojiPresentation(point);
    }

    static boolean isEmojiModifier(int point) {
        return CharacterData.of(point).isEmojiModifier(point);
    }

    static boolean isEmojiModifierBase(int point) {
        return CharacterData.of(point).isEmojiModifierBase(point);
    }

    static boolean isEmojiComponent(int point) {
        return CharacterData.of(point).isEmojiComponent(point);
    }

    static boolean isExtendedPictographic(int point) {
        return CharacterData.of(point).isExtendedPictographic(point);
    }

    static boolean isIdentifierIgnorable(char unit) {
        return isIdentifierIgnorable((int) unit);
    }

    static boolean isIdentifierIgnorable(int point) {
        return CharacterData.of(point).isIdentifierIgnorable(point);
    }

    static boolean isMirrored(char unit) {
        return isMirrored((int) unit);
    }

    static boolean isMirrored(int point) {
        return CharacterData.of(point).isMirrored(point);
    }

    static boolean isUnicodeIdentifierStart(char unit) {
        return isUnicodeIdentifierStart((int) unit);
    }

    static boolean isUnicodeIdentifierStart(int point) {
        return CharacterData.of(point).isUnicodeIdentifierStart(point);
    }

    static boolean isUnicodeIdentifierPart(char unit) {
        return isUnicodeIdentifierPart((int) unit);
    }

    static boolean isUnicodeIdentifierPart(int point) {
        return CharacterData.of(point).isUnicodeIdentifierPart(point);
    }

    static boolean isIdeographic(int point) {
        return CharacterData.of(point).isIdeographic(point);
    }

    static byte getDirectionality(char unit) {
        return getDirectionality((int) unit);
    }

    static byte getDirectionality(int point) {
        return CharacterData.of(point).getDirectionality(point);
    }

    static int getNumericValue(int point) {
        return CharacterData.of(point).getNumericValue(point);
    }

    static boolean isAlphabetic(int point) {
        return Character.isLetter(point) || Character.getType(point) == Character.LETTER_NUMBER
                || CharacterData.of(point).isOtherAlphabetic(point);
    }

    static boolean isLetterOrDigit(int point) {
        return Character.isLetter(point) || Character.isDigit(point);
    }

    static boolean isTitleCase(int point) {
        return Character.getType(point) == Character.TITLECASE_LETTER;
    }

    static boolean isSpaceChar(int point) {
        int type = Character.getType(point);
        return type == Character.SPACE_SEPARATOR || type == Character.LINE_SEPARATOR
                || type == Character.PARAGRAPH_SEPARATOR;
    }

    static boolean isJavaLetter(char unit) {
        return Character.isJavaIdentifierStart(unit);
    }

    static boolean isJavaLetterOrDigit(char unit) {
        return Character.isJavaIdentifierPart(unit);
    }

    static boolean isSpace(char unit) {
        return unit == ' ' || unit == '\t' || unit == '\n' || unit == '\f' || unit == '\r';
    }

    static int compareTo(Character value, Character other) {
        return value.charValue() - other.charValue();
    }

    static char reverseBytes(char unit) {
        return (char) (unit << 8 | unit >> 8);
    }

    static boolean isSurrogatePair(char high, char low) {
        return Character.isHighSurrogate(high) && Character.isLowSurrogate(low);
    }

    static int toChars(int point, char[] units, int at) {
        if (Character.isBmpCodePoint(point)) {
            units[at] = (char) point;
            return 1;
        }
        if (!Character.isValidCodePoint(point)) {
            throw new IllegalArgumentException(
                    String.format("Not a valid Unicode code point: 0x%X", point));
        }
        // The second one first, so that an array too short stays as it is.
        units[at + 1] = Character.lowSurrogate(point);
        units[at] = Character.highSurrogate(point);
        return 2;
    }

    static int codePointAt(char[] units, int at) {
        return pointAt(units, at, units.length);
    }

    static int codePointAt(char[] units, int at, int limit) {
        if (at >= limit || limit < 0 || limit > units.length) {
            throw new IndexOutOfBoundsException();
        }
        return pointAt(units, at, limit);
    }

    private static int pointAt(char[] units, int at, int limit) {
        char high = units[at];
        return at + 1 < limit && isSurrogatePair(high, units[at + 1])
                ? Character.toCodePoint(high, units[at + 1]) : high;
    }

    static int codePointBefore(char[] units, int at) {
        return pointBefore(units, at, 0);
    }

    static int codePointBefore(char[] units, int at, int start) {
        if (at <= start || start < 0 || start >= units.length) {
            throw new IndexOutOfBoundsException();
        }
        return pointBefore(units, at, start);
    }

    private static int pointBefore(char[] units, int at, int start) {
        char low = units[at - 1];
        return at - 1 > start && isSurrogatePair(units[at - 2], low)
                ? Character.toCodePoint(units[at - 2], low) : low;
    }

    static int codePointCount(char[] units, int offset, int count) {
        if (count > units.length - offset || offset < 0 || count < 0) {
            throw new IndexOutOfBoundsException();
        }
        int points = count;
        for (int i = offset; i + 1 < offset + count; i++) {
            if (isSurrogatePair(units[i], units[i + 1])) {
                points--;
                i++;
            }
        }
        return points;
    }

    static int offsetByCodePoints(char[] units, int start, int count, int index, int points) {
        if (count > units.length - start || start < 0 || count < 0 || index < start || index > start + count) {
            throw new IndexOutOfBoundsException();
        }
        return start + new String(units, start, count).offsetByCodePoints(index - start, points);
    }

    static int codePointAt(CharSequence text, int at) {
        char high = text.charAt(at);
        return at + 1 < text.length() && isSurrogatePair(high, text.charAt(at + 1))
                ? Character.toCodePoint(high, text.charAt(at + 1)) : high;
    }

    static int codePointBefore(CharSequence text, int at) {
        char low = text.charAt(at - 1);
        return at > 1 && isSurrogatePair(text.charAt(at - 2), low)
                ? Character.toCodePoint(text.charAt(at - 2), low) : low;
    }

    static int codePointCount(CharSequence text, int begin, int end) {
        if (begin < 0 || end > text.length() || begin > end) {
            throw new IndexOutOfBoundsException();
        }
        return text.toString().codePointCount(begin, end);
    }

    static int offsetByCodePoints(CharSequence text, int index, int points) {
        return text.toString().offsetByCodePoints(index, points);
    }
}
