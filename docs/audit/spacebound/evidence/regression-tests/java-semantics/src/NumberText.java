// Number <-> text conversions swept over many values: Float/Double toString
// (shortest repr), hex strings, parseDouble/parseFloat of long and hard inputs,
// Integer/Long toString and parse in every radix, BigDecimal conversions, and
// Formatter rounding (HALF_UP, unlike C printf). Each block prints a checksum, so a
// mismatch points at a range of the sequence.
import java.math.*;
import java.util.*;

public class NumberText {
    static long seed = 0x5DEECE66DL;
    static long next() {
        seed ^= seed << 13;
        seed ^= seed >>> 7;
        seed ^= seed << 17;
        return seed;
    }
    static void p(String k, Object v) { System.out.println(k + " = " + v); }
    static long mix(long h, String s) { return h * 1000003 + s.hashCode(); }

    public static void main(String[] args) {
        for (int block = 0; block < 10; block++) {
            long h = 0, hf = 0, hx = 0;
            for (int i = 0; i < 2000; i++) {
                long bits = next();
                double d = Double.longBitsToDouble(bits);
                String s = Double.toString(d);
                h = mix(h, s);
                if (Double.doubleToLongBits(Double.parseDouble(s)) != Double.doubleToLongBits(d)) p("double roundtrip FAIL", s);
                float f = Float.intBitsToFloat((int) (bits >>> 16));
                String sf = Float.toString(f);
                hf = mix(hf, sf);
                if (Float.floatToIntBits(Float.parseFloat(sf)) != Float.floatToIntBits(f)) p("float roundtrip FAIL", sf);
                hx = mix(hx, Double.toHexString(d) + Float.toHexString(f));
            }
            p("toString block " + block, h + " " + hf + " " + hx);
        }
        // Values with few digits, where shortest-repr algorithms differ most.
        long h = 0;
        for (int i = 1; i <= 3000; i++) {
            double d = i / 1000.0;
            float f = i / 1000.0f;
            h = mix(h, d + " " + f + " " + (d * 1e22) + " " + (f * 1e10f) + " " + (d * 1e-7) + " " + (float) (d * 1e-5));
        }
        p("decimal fractions", h);
        for (double d : new double[]{1e7, 1e-3, 9.999999999999999E-4, 1.0E21, 1e22, 1e23, 4.9e-324, Double.MAX_VALUE,
                Double.MIN_NORMAL, 100.0, -0.0, 2.2250738585072012e-308, 1.0 / 3, 2.0 / 3, 9007199254740993.0, 5e-10}) {
            p("d", d + " " + (float) d + " " + Double.toHexString(d));
        }
        String[] hard = {
            "1.00000017881393421514957253748434595763683319091796875",
            "1.00000017881393432617187499", "2.4703282292062327e-324", "2.4703282292062328e-324",
            "7.4109846876186981626485318930233205854758970392148714663837852375101326090531312779794975454245398856969484704316857659638998506553390969459816219401617281718945106978546710679176872575177347315553307795408549809608457500958111373034747658096871009590975442271004757307809711118935784838675653998783503015228055934046593739791790738723868299395818481660169122019456499931289798411362062484498678713572180352209017023903285791732520220528974020802906854021606612375549983402671300035812486479041385743401875520901590172592547146296175134159774938718574737870961645638908718119841271673056017045493004705269590165763776884908267986972573366521765567941072508764337560846003984904972149117463085539556354188641513168478436313080237596295773983001708984374e-324",
            "1.7976931348623158e308", "1.7976931348623159e308", "0x1.fffffep127", "0x1.ffffffp127", "0x1p-1074", "0x1p-1075",
            "0x1.8p-1074", "100000000000000000000000000000000000000000000000000e-30", "  12.5  ", "+.5", "5.", "-Infinity",
            "NaN", "1e400", "-1e-400", "1_000", "0x10", "Infinityd", "1.5f", "2D", ".e1", "", "1e+", "12abc"};
        for (String s : hard) {
            String r;
            try { r = Long.toHexString(Double.doubleToLongBits(Double.parseDouble(s))); } catch (NumberFormatException e) { r = "NFE " + e.getMessage(); }
            String rf;
            try { rf = Integer.toHexString(Float.floatToIntBits(Float.parseFloat(s))); } catch (NumberFormatException e) { rf = "NFE " + e.getMessage(); }
            p("parse [" + (s.length() > 40 ? s.substring(0, 40) + "..." : s) + "]", r + " | " + rf);
        }
        long hi = 0;
        for (int radix = 0; radix <= 37; radix++) {
            for (int i = 0; i < 100; i++) {
                long v = next();
                String a = Integer.toString((int) v, radix), b = Long.toString(v, radix);
                String c = Integer.toUnsignedString((int) v, radix), e = Long.toUnsignedString(v, radix);
                hi = mix(hi, a + b + c + e);
                if (radix >= 2 && radix <= 36) {
                    if (Integer.parseInt(a, radix) != (int) v || Long.parseLong(b, radix) != v
                            || Integer.parseUnsignedInt(c, radix) != (int) v || Long.parseUnsignedLong(e, radix) != v)
                        p("radix roundtrip FAIL", radix + " " + v);
                }
            }
        }
        p("radix", hi);
        for (String s : new String[]{"2147483648", "-2147483649", "4294967296", "9223372036854775808", "-9223372036854775809",
                "18446744073709551616", "+", "-", "", "0x1", " 1", "1 ", "١٢", "１２３", "--1", "+-1"}) {
            String r;
            try { r = "" + Integer.parseInt(s); } catch (NumberFormatException e) { r = "NFE " + e.getMessage(); }
            String l;
            try { l = "" + Long.parseLong(s); } catch (NumberFormatException e) { l = "NFE " + e.getMessage(); }
            String u;
            try { u = "" + Long.parseUnsignedLong(s); } catch (NumberFormatException e) { u = "NFE " + e.getMessage(); }
            p("parseInt [" + s + "]", r + " | " + l + " | " + u);
        }
        // Formatter: Java rounds half up on the exact decimal value, C rounds half even.
        double[] halves = {0.5, 1.5, 2.5, -0.5, -2.5, 0.125, 0.375, 1.005, 2.675, 1234567.5, 0.05, 0.15, 99.995, 1e-5, -0.0, 3.0e20};
        for (double d : halves) {
            p("fmt " + d, String.format(Locale.ROOT, "%.0f|%.1f|%.2f|%.3f|%e|%.2e|%g|%.3g|%a|%,.2f|%+.1f|% d", d, d, d, d, d, d, d, d, d, d, d, (long) d));
        }
        p("fmt special", String.format(Locale.ROOT, "%f %e %g %a %.2f %10.3f|%-10.3f|%010.2f", Double.NaN, Double.POSITIVE_INFINITY, -Double.MAX_VALUE, Double.MIN_VALUE, -Double.NEGATIVE_INFINITY, Math.PI, Math.E, -1.5));
        p("fmt int", String.format(Locale.ROOT, "%x %X %o %08d %(d %-6d| %,d %c %c %b %b %h %%  %n", -1, 255L, 8, -42, -7, 3, 1234567890L, 65, 0x1F600, null, "", "hi").replace("\n", "\\n"));
        p("fmt float arg", String.format(Locale.ROOT, "%.10f %.20f %s", 0.1f, 0.1, 0.1f));
        long hfmt = 0;
        for (int i = 0; i < 3000; i++) {
            double d = Double.longBitsToDouble(next());
            if (Math.abs(d) > 1e30) d = (next() % 1000000) / 997.0;
            hfmt = mix(hfmt, String.format(Locale.ROOT, "%.3f %.6e %.5g", d, d, d));
        }
        p("fmt sweep", hfmt);
        for (String s : new String[]{"0.1", "1e-7", "123456789012345678901234567890.5", "-0", "1E+10", "100.00"}) {
            BigDecimal b = new BigDecimal(s);
            p("BigDecimal " + s, b + " " + b.toPlainString() + " " + b.toEngineeringString() + " " + b.doubleValue() + " " + b.floatValue() + " " + b.longValue() + " " + b.setScale(1, RoundingMode.HALF_EVEN) + " " + b.stripTrailingZeros() + " " + b.hashCode());
        }
        p("BigDecimal(double)", new BigDecimal(0.1) + " " + BigDecimal.valueOf(0.1) + " " + new BigDecimal(1.0f / 3));
        p("BigInteger", BigInteger.valueOf(Long.MIN_VALUE).negate() + " " + new BigInteger("123456789012345678901234567890").toString(36) + " " + BigInteger.TWO.pow(100).doubleValue());
    }
}
