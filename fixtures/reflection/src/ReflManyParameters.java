import java.lang.reflect.*;
import java.util.*;

/** Methods and constructors with many parameters, up to what a class file can have. */
public class ReflManyParameters {
    record Wide(
        int p0, String p1, long p2, byte[] p3, double p4, char p5, Object p6,
        int p7, String p8, long p9, byte[] p10, double p11, char p12, Object p13,
        int p14, String p15, long p16, byte[] p17, double p18, char p19, Object p20,
        int p21, String p22, long p23, byte[] p24, double p25, char p26, Object p27,
        int p28, String p29, long p30, byte[] p31, double p32, char p33, Object p34,
        int p35, String p36, long p37, byte[] p38, double p39, char p40, Object p41,
        int p42, String p43, long p44, byte[] p45, double p46, char p47, Object p48,
        int p49, String p50, long p51, byte[] p52, double p53, char p54, Object p55,
        int p56, String p57, long p58, byte[] p59, double p60, char p61, Object p62,
        int p63, String p64, long p65, byte[] p66, double p67, char p68, Object p69,
        int p70, String p71, long p72, byte[] p73, double p74, char p75, Object p76) { }

    public String join(
        int p0, String p1, long p2, byte[] p3, double p4, char p5, Object p6,
        int p7, String p8, long p9, byte[] p10, double p11, char p12, Object p13,
        int p14, String p15, long p16, byte[] p17, double p18, char p19, Object p20,
        int p21, String p22, long p23, byte[] p24, double p25, char p26, Object p27,
        int p28, String p29, long p30, byte[] p31, double p32, char p33, Object p34,
        int p35, String p36, long p37, byte[] p38, double p39, char p40, Object p41,
        int p42, String p43, long p44, byte[] p45, double p46, char p47, Object p48,
        int p49, String p50, long p51, byte[] p52, double p53, char p54, Object p55,
        int p56, String p57, long p58, byte[] p59, double p60, char p61, Object p62,
        int p63, String p64, long p65, byte[] p66, double p67, char p68, Object p69,
        int p70, String p71, long p72, byte[] p73, double p74, char p75, Object p76,
        int p77, String p78, long p79, byte[] p80, double p81, char p82, Object p83,
        int p84, String p85, long p86, byte[] p87, double p88, char p89, Object p90,
        int p91, String p92, long p93, byte[] p94, double p95, char p96, Object p97,
        int p98, String p99, long p100, byte[] p101, double p102, char p103, Object p104) {
        return p0 + p1 + p2 + p3[0] + p4 + p5 + p6 + " " + p98 + p99 + p100 + p101[0] + p102 + p103 + p104;
    }

    static Object[] values(int count) {
        Object[] values = new Object[count];
        for (int i = 0; i < count; i++) {
            values[i] = switch (i % 7) {
                case 0 -> i;
                case 1 -> "s" + i;
                case 2 -> (long) i;
                case 3 -> new byte[] {(byte) i};
                case 4 -> i / 2.0;
                case 5 -> (char) ('a' + i % 26);
                default -> List.of(i);
            };
        }
        return values;
    }

    static void print(Executable e) {
        System.out.println(e.getParameterCount() + " " + e.getParameterTypes().length + " "
            + e.getGenericParameterTypes().length + " " + e.getParameters().length + " " + e.getParameterAnnotations().length);
        System.out.println(e);
    }

    public static void main(String[] args) throws Exception {
        Constructor<?> constructor = Wide.class.getDeclaredConstructors()[0];
        print(constructor);
        Wide wide = (Wide) constructor.newInstance(values(77));
        System.out.println(wide.p0() + " " + wide.p1() + " " + wide.p73()[0] + " " + wide.p74() + " " + wide.p76());
        Method method = Arrays.stream(ReflManyParameters.class.getMethods())
            .filter(m -> m.getName().equals("join")).findFirst().orElseThrow();
        print(method);
        System.out.println(method.invoke(new ReflManyParameters(), values(105)));
        System.out.println(method.equals(ReflManyParameters.class.getMethod("join", method.getParameterTypes())));
        System.out.println(method.getName() == method.getName() ? "same name" : "another name");
        System.out.println(method.getName() == "join");
        System.out.println(Wide.class.isAssignableFrom(Record.class) + " " + Record.class.isAssignableFrom(Wide.class)
            + " " + Record.class.isAssignableFrom(Wide.class) + " " + Object[].class.isAssignableFrom(Wide[].class));
        System.out.println(List.of(ArrayList.class.getInterfaces()) + " " + (ArrayList.class.getInterfaces() == ArrayList.class.getInterfaces())
            + " " + List.of(ArrayList.class.getInterfaces()));
    }
}
