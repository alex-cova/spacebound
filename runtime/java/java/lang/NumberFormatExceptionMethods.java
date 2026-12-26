package java.lang;

/** Methods of <code>NumberFormatException</code>, for classes of the JDK. See the README of these sources. */
final class NumberFormatExceptionMethods {
    static NumberFormatException forInputString(String s, int radix) {
        return new NumberFormatException(
                "For input string: \"" + s + "\"" + (radix == 10 ? "" : " under radix " + radix));
    }

    static NumberFormatException forCharSequence(CharSequence s, int beginIndex, int endIndex, int errorIndex) {
        return new NumberFormatException("Error at index " + (errorIndex - beginIndex) + " in: \""
                + s.subSequence(beginIndex, endIndex) + "\"");
    }
}
