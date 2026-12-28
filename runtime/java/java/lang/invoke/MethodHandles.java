package java.lang.invoke;

import java.lang.invoke.MethodHandle.Combined;
import java.lang.reflect.Array;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Member;
import java.lang.reflect.Method;
import java.lang.reflect.MethodMethods;
import java.lang.reflect.Modifier;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Iterator;
import java.util.List;
import java.util.Objects;
import jdk.internal.reflect.CallerSensitive;
import jdk.internal.reflect.Reflection;
import sun.invoke.util.Wrapper;

/**
 * Finds and combines method handles. Those of members call them by reflection, so a program needs
 * the data about them. The compiler does the work of the methods for variable handles.
 */
public class MethodHandles {
    private MethodHandles() {}

    @CallerSensitive
    public static Lookup lookup() {
        return new Lookup(Reflection.getCallerClass(), Lookup.FULL_POWER_MODES);
    }

    public static Lookup publicLookup() {
        return new Lookup(Object.class, Lookup.UNCONDITIONAL);
    }

    public static Lookup privateLookupIn(Class<?> targetClass, Lookup caller) throws IllegalAccessException {
        if (targetClass.isPrimitive()) {
            throw new IllegalArgumentException(targetClass + " is a primitive class");
        }
        if (targetClass.isArray()) {
            throw new IllegalArgumentException(targetClass + " is an array class");
        }
        if ((caller.lookupModes() & Lookup.MODULE) == 0) {
            throw new IllegalAccessException("caller does not have PRIVATE and MODULE lookup mode: " + caller);
        }
        Module from = caller.lookupClass().getModule();
        Module to = targetClass.getModule();
        if (from != to && !to.isOpen(targetClass.getPackageName(), from)) {
            throw new IllegalAccessException("module " + to + " does not open " + targetClass.getPackageName() + " to " + from);
        }
        return new Lookup(targetClass, Lookup.FULL_POWER_MODES & ~Lookup.ORIGINAL);
    }

    public static <T> T classData(Lookup lookup, String name, Class<T> type) throws IllegalAccessException {
        if (!"_".equals(name)) {
            throw new IllegalArgumentException("name must be \"_\": " + name);
        }
        return null;
    }

    public static <T> T classDataAt(Lookup lookup, String name, Class<T> type, int index)
            throws IllegalAccessException {
        if (!"_".equals(name)) {
            throw new IllegalArgumentException("name must be \"_\": " + name);
        }
        return null;
    }

    public static <T extends Member> T reflectAs(Class<T> expected, MethodHandle target) {
        if (target instanceof OfMember member) {
            return expected.cast(member.member);
        }
        throw new IllegalArgumentException("not a direct method handle");
    }

    public static native VarHandle arrayElementVarHandle(Class<?> arrayClass);

    public static native VarHandle byteArrayViewVarHandle(Class<?> viewArrayClass, ByteOrder byteOrder);

    public static native VarHandle byteBufferViewVarHandle(Class<?> viewArrayClass, ByteOrder byteOrder);

    /** The rules for the access that one class has to members of others. */
    public static final class Lookup {
        public enum ClassOption {
            NESTMATE,
            STRONG
        }

        public static final int PUBLIC = Modifier.PUBLIC;
        public static final int PRIVATE = Modifier.PRIVATE;
        public static final int PROTECTED = Modifier.PROTECTED;
        public static final int PACKAGE = Modifier.STATIC;
        public static final int MODULE = PACKAGE << 1;
        public static final int UNCONDITIONAL = PACKAGE << 2;
        public static final int ORIGINAL = PACKAGE << 3;
        static final int FULL_POWER_MODES = PUBLIC | PRIVATE | PROTECTED | PACKAGE | MODULE | ORIGINAL;

        private final Class<?> lookupClass;
        private final Class<?> previous;
        private final int modes;

        Lookup(Class<?> lookupClass, int modes) {
            this(lookupClass, null, modes);
        }

        private Lookup(Class<?> lookupClass, Class<?> previous, int modes) {
            this.lookupClass = lookupClass;
            this.previous = previous;
            this.modes = modes;
        }

        public Class<?> lookupClass() {
            return lookupClass;
        }

        public Class<?> previousLookupClass() {
            return previous;
        }

        public int lookupModes() {
            return modes;
        }

        public boolean hasPrivateAccess() {
            return hasFullPrivilegeAccess();
        }

        public boolean hasFullPrivilegeAccess() {
            return (modes & (PRIVATE | MODULE)) == (PRIVATE | MODULE);
        }

        public Lookup in(Class<?> requested) {
            if (requested == lookupClass) {
                return this;
            }
            if (requested.isPrimitive() || requested.isArray()) {
                throw new IllegalArgumentException(requested + (requested.isArray() ? " is an array class" : " is a primitive class"));
            }
            if (modes == UNCONDITIONAL) {
                return new Lookup(requested, modes);
            }
            int kept = modes & ~(PROTECTED | ORIGINAL);
            Class<?> before = previous;
            if (lookupClass.getModule() != requested.getModule()) {
                kept = before != null && before.getModule() != requested.getModule() ? 0 : kept & ~(MODULE | PACKAGE | PRIVATE);
                before = lookupClass;
            }
            if (!lookupClass.getPackageName().equals(requested.getPackageName())) {
                kept &= ~(PACKAGE | PRIVATE);
            }
            if (lookupClass.getNestHost() != requested.getNestHost()) {
                kept &= ~PRIVATE;
            }
            return new Lookup(requested, before, kept);
        }

        public Lookup dropLookupMode(int mode) {
            int kept = modes & ~(mode | PROTECTED | ORIGINAL);
            switch (mode) {
                case PUBLIC: kept &= ~FULL_POWER_MODES; break;
                case MODULE: kept &= ~(PACKAGE | PRIVATE); break;
                case PACKAGE: kept &= ~PRIVATE; break;
                case PROTECTED:
                case PRIVATE:
                case ORIGINAL:
                case UNCONDITIONAL: break;
                default: throw new IllegalArgumentException(mode + " is not a valid mode to drop");
            }
            return new Lookup(lookupClass, previous, kept);
        }

        @Override
        public String toString() {
            String name = lookupClass.getName() + (previous == null ? "" : "/" + previous.getName());
            switch (modes) {
                case 0: return name + "/noaccess";
                case UNCONDITIONAL: return name + "/publicLookup";
                case PUBLIC: return name + "/public";
                case PUBLIC | MODULE: return name + "/module";
                case PUBLIC | PACKAGE:
                case PUBLIC | MODULE | PACKAGE: return name + "/package";
                case PUBLIC | PACKAGE | PRIVATE:
                case PUBLIC | MODULE | PACKAGE | PRIVATE: return name + "/private";
                case PUBLIC | PACKAGE | PRIVATE | PROTECTED:
                case PUBLIC | MODULE | PACKAGE | PRIVATE | PROTECTED:
                case FULL_POWER_MODES: return name;
                default: return name + "/" + Integer.toHexString(modes);
            }
        }

        public Class<?> defineClass(byte[] bytes) throws IllegalAccessException {
            throw new UnsupportedOperationException(
                    "MethodHandles.Lookup.defineClass is not supported: a native image has no JVM to load class bytes");
        }

        public Lookup defineHiddenClass(byte[] bytes, boolean initialize, ClassOption... options)
                throws IllegalAccessException {
            throw new UnsupportedOperationException(
                    "MethodHandles.Lookup.defineHiddenClass is not supported: a native image has no JVM to load class bytes");
        }

        public Lookup defineHiddenClassWithClassData(
                byte[] bytes, Object classData, boolean initialize, ClassOption... options)
                throws IllegalAccessException {
            throw new UnsupportedOperationException(
                    "MethodHandles.Lookup.defineHiddenClassWithClassData is not supported: a native image has no JVM to load class bytes");
        }

        public MethodHandle findSpecial(Class<?> refc, String name, MethodType type, Class<?> specialCaller)
                throws NoSuchMethodException, IllegalAccessException {
            checkSpecialCaller(specialCaller, refc);
            Method method = find(refc, name, type, "/invokeSpecial");
            if (Modifier.isStatic(method.getModifiers())) {
                throw new IllegalAccessException("no such method: " + text(refc, name, type) + "/invokeSpecial");
            }
            return ofSpecial(method, refc, specialCaller);
        }

        public MethodHandle unreflectSpecial(Method m, Class<?> specialCaller) throws IllegalAccessException {
            checkSpecialCaller(specialCaller, m.getDeclaringClass());
            return ofSpecial(m, m.getDeclaringClass(), specialCaller);
        }

        public MethodHandleInfo revealDirect(MethodHandle target) {
            if (!(target.asFixedArity() instanceof OfMember direct)) {
                throw new IllegalArgumentException("not a direct method handle");
            }
            try {
                check(direct.member, direct.member.getDeclaringClass(), false);
            } catch (IllegalAccessException e) {
                throw new IllegalArgumentException(e);
            }
            return new Revealed(direct);
        }

        public Class<?> findClass(String name) throws ClassNotFoundException, IllegalAccessException {
            return accessClass(Class.forName(name, false, lookupClass.getClassLoader()));
        }

        public <T> Class<T> accessClass(Class<T> target) throws IllegalAccessException {
            if (!Reflection.verifyMemberAccess(lookupClass, target, null, Modifier.PUBLIC)) {
                throw new IllegalAccessException("access violation: " + target + ", from " + this);
            }
            return target;
        }

        public <T> Class<T> ensureInitialized(Class<T> target) throws IllegalAccessException {
            accessClass(target);
            try {
                Class.forName(target.getName(), true, target.getClassLoader());
            } catch (ClassNotFoundException e) {
                throw new NoClassDefFoundError(target.getName());
            }
            return target;
        }

        public MethodHandle findStatic(Class<?> refc, String name, MethodType type)
                throws NoSuchMethodException, IllegalAccessException {
            Method method = find(refc, name, type, "/invokeStatic");
            if (!Modifier.isStatic(method.getModifiers())) {
                throw new IllegalAccessException("no such method: " + text(refc, name, type) + "/invokeStatic");
            }
            return unreflect(method);
        }

        public MethodHandle findVirtual(Class<?> refc, String name, MethodType type)
                throws NoSuchMethodException, IllegalAccessException {
            if (refc == MethodHandle.class && (name.equals("invokeExact") || name.equals("invoke"))) {
                return name.equals("invoke") ? invoker(type) : exactInvoker(type);
            }
            if (refc.isArray() && name.equals("clone") && type.parameterCount() == 0) {
                return arrayClone(refc);
            }
            Method method = find(refc, name, type, refc.isInterface() ? "/invokeInterface" : "/invokeVirtual");
            if (Modifier.isStatic(method.getModifiers())) {
                throw new IllegalAccessException("no such method: " + text(refc, name, type) + "/invokeVirtual");
            }
            return ofMethod(method, refc);
        }

        public MethodHandle findConstructor(Class<?> refc, MethodType type)
                throws NoSuchMethodException, IllegalAccessException {
            if (refc.isArray()) {
                throw new NoSuchMethodException("no constructor for array class: " + refc.getName());
            }
            if (type.returnType() == void.class) {
                for (Constructor<?> constructor : refc.getDeclaredConstructors()) {
                    if (Arrays.equals(constructor.getParameterTypes(), type.ptypes())) {
                        return unreflectConstructor(constructor);
                    }
                }
            }
            throw new NoSuchMethodException("no such constructor: " + text(refc, "<init>", type) + "/newInvokeSpecial");
        }

        private void checkSpecialCaller(Class<?> specialCaller, Class<?> refc) throws IllegalAccessException {
            boolean isAbove = refc.isInterface() && refc.isAssignableFrom(specialCaller);
            if ((modes & (PRIVATE | MODULE)) != (PRIVATE | MODULE) || specialCaller != lookupClass && !isAbove) {
                throw new IllegalAccessException(
                        "no private access for invokespecial: " + specialCaller + ", from " + from());
            }
        }

        private MethodHandle ofSpecial(Method method, Class<?> refc, Class<?> specialCaller) throws IllegalAccessException {
            check(method, refc, method.isAccessible());
            // As the instruction does, it starts at the superclass of the caller.
            if (refc != specialCaller && !refc.isInterface() && refc.isAssignableFrom(specialCaller)) {
                Method nearest = find(
                        specialCaller.getSuperclass(), method.getName(),
                        MethodType.methodType(method.getReturnType(), method.getParameterTypes()));
                method = nearest == null ? method : nearest;
            }
            if (Modifier.isAbstract(method.getModifiers())) {
                throw new AbstractMethodError(method.toString());
            }
            Class<?> receiver = method.getDeclaringClass().isAssignableFrom(specialCaller) ? specialCaller : refc;
            MethodHandle handle = new OfMethod(method, receiver, true);
            return method.isVarArgs() ? handle.withVarargs(true) : handle;
        }

        public MethodHandle bind(Object receiver, String name, MethodType type)
                throws NoSuchMethodException, IllegalAccessException {
            return findVirtual(receiver.getClass(), name, type).bindTo(receiver);
        }

        public MethodHandle findGetter(Class<?> refc, String name, Class<?> type)
                throws NoSuchFieldException, IllegalAccessException {
            return ofField(find(refc, name, type, false, "/getField"), refc, false);
        }

        public MethodHandle findSetter(Class<?> refc, String name, Class<?> type)
                throws NoSuchFieldException, IllegalAccessException {
            return ofField(find(refc, name, type, false, "/putField"), refc, true);
        }

        public MethodHandle findStaticGetter(Class<?> refc, String name, Class<?> type)
                throws NoSuchFieldException, IllegalAccessException {
            return ofField(find(refc, name, type, true, "/getStatic"), refc, false);
        }

        public MethodHandle findStaticSetter(Class<?> refc, String name, Class<?> type)
                throws NoSuchFieldException, IllegalAccessException {
            return ofField(find(refc, name, type, true, "/putStatic"), refc, true);
        }

        public native VarHandle findVarHandle(Class<?> recv, String name, Class<?> type)
                throws NoSuchFieldException, IllegalAccessException;

        public native VarHandle findStaticVarHandle(Class<?> decl, String name, Class<?> type)
                throws NoSuchFieldException, IllegalAccessException;

        public native VarHandle unreflectVarHandle(Field f) throws IllegalAccessException;

        public MethodHandle unreflect(Method m) throws IllegalAccessException {
            return ofMethod(m, m.getDeclaringClass());
        }

        public MethodHandle unreflectConstructor(Constructor<?> c) throws IllegalAccessException {
            Class<?> made = c.getDeclaringClass();
            check(c, made, c.isAccessible());
            Constructor<?> own;
            try {
                own = made.getDeclaredConstructor(c.getParameterTypes());
            } catch (NoSuchMethodException e) {
                throw new InternalError(e);
            }
            own.setAccessible(true);
            MethodHandle handle = new OfConstructor(own);
            return c.isVarArgs() ? handle.withVarargs(true) : handle;
        }

        public MethodHandle unreflectGetter(Field f) throws IllegalAccessException {
            return ofField(f, f.getDeclaringClass(), false);
        }

        public MethodHandle unreflectSetter(Field f) throws IllegalAccessException {
            return ofField(f, f.getDeclaringClass(), true);
        }

        private MethodHandle ofMethod(Method m, Class<?> refc) throws IllegalAccessException {
            check(m, refc, m.isAccessible());
            Method own;
            try {
                own = m.getDeclaringClass().getDeclaredMethod(m.getName(), m.getParameterTypes());
                if (own.getReturnType() != m.getReturnType()) {
                    own = m;
                }
            } catch (NoSuchMethodException e) {
                own = m;
            }
            if (own != m) {
                own.setAccessible(true);
            }
            MethodHandle handle = new OfMethod(own, refc, false);
            return m.isVarArgs() ? handle.withVarargs(true) : handle;
        }

        private MethodHandle ofField(Field f, Class<?> refc, boolean isSetter) throws IllegalAccessException {
            check(f, refc, f.isAccessible());
            if (isSetter && Modifier.isFinal(f.getModifiers()) && (Modifier.isStatic(f.getModifiers()) || !f.isAccessible())) {
                throw new IllegalAccessException("final field has no write access: " + refc.getName() + "." + f.getName()
                        + "/" + f.getType().getName() + (Modifier.isStatic(f.getModifiers()) ? "/putStatic" : "/putField")
                        + ", from " + from());
            }
            Field own;
            try {
                own = f.getDeclaringClass().getDeclaredField(f.getName());
            } catch (NoSuchFieldException e) {
                throw new InternalError(e);
            }
            own.setAccessible(true);
            return new OfField(own, refc, isSetter);
        }

        private Method find(Class<?> refc, String name, MethodType type, String kind) throws NoSuchMethodException {
            if (!name.startsWith("<")) {
                Method found = find(refc, name, type);
                if (found != null) {
                    return found;
                }
            }
            throw new NoSuchMethodException("no such method: " + text(refc, name, type) + kind);
        }

        private static Method find(Class<?> refc, String name, MethodType type) {
            for (Class<?> c = refc; c != null; c = c.getSuperclass()) {
                for (Method method : c.getDeclaredMethods()) {
                    if (method.getName().equals(name) && method.getReturnType() == type.returnType()
                            && Arrays.equals(method.getParameterTypes(), type.ptypes())) {
                        return method;
                    }
                }
            }
            for (Class<?> c = refc; c != null; c = c.getSuperclass()) {
                for (Class<?> parent : c.getInterfaces()) {
                    Method found = find(parent, name, type);
                    if (found != null && !Modifier.isStatic(found.getModifiers())) {
                        return found;
                    }
                }
            }
            return refc.isInterface() ? find(Object.class, name, type) : null;
        }

        private Field find(Class<?> refc, String name, Class<?> type, boolean isStatic, String kind)
                throws NoSuchFieldException, IllegalAccessException {
            String text = "no such field: " + refc.getName() + "." + name + "/" + type.getName() + kind;
            for (Class<?> c = refc; c != null; c = c.getSuperclass()) {
                for (Field field : c.getDeclaredFields()) {
                    if (field.getName().equals(name) && field.getType() == type) {
                        if (Modifier.isStatic(field.getModifiers()) != isStatic) {
                            throw new IllegalAccessException(text);
                        }
                        return field;
                    }
                }
            }
            throw new NoSuchFieldException(text);
        }

        private void check(Member member, Class<?> refc, boolean isAccessible) throws IllegalAccessException {
            if (isAccessible) {
                return;
            }
            int modifiers = member.getModifiers();
            boolean allowed = Reflection.verifyMemberAccess(lookupClass, member.getDeclaringClass(), refc, modifiers);
            if (allowed && Modifier.isPrivate(modifiers)) {
                allowed = (modes & PRIVATE) != 0;
            } else if (allowed && !Modifier.isPublic(modifiers)) {
                allowed = (modes & PACKAGE) != 0 || Modifier.isProtected(modifiers) && (modes & PROTECTED) != 0;
            }
            if (!allowed) {
                String kind = Modifier.isPublic(modifiers) ? "class is not public"
                        : Modifier.isPrivate(modifiers) ? "member is private"
                        : Modifier.isProtected(modifiers) ? "member is protected" : "member is private to package";
                throw new IllegalAccessException(kind + ": " + member + ", from " + from());
            }
        }

        private String from() {
            return "class " + this + " (" + lookupClass.getModule() + ")";
        }

        private static String text(Class<?> refc, String name, MethodType type) {
            return refc.getName() + "." + name + type;
        }
    }

    /** Calls a member that reflection found. */
    private abstract static class OfMember extends MethodHandle {
        final Member member;

        OfMember(MethodType type, Member member) {
            super(type);
            this.member = member;
        }

        abstract int referenceKind();
    }

    /** Tells which member a handle calls. */
    private static final class Revealed implements MethodHandleInfo {
        private final OfMember handle;
        private final Member member;

        Revealed(OfMember handle) {
            this.handle = handle;
            this.member = handle.member;
        }

        @Override
        public int getReferenceKind() {
            return handle.referenceKind();
        }

        @Override
        public Class<?> getDeclaringClass() {
            return member.getDeclaringClass();
        }

        @Override
        public String getName() {
            return member instanceof Constructor ? "<init>" : member.getName();
        }

        @Override
        public MethodType getMethodType() {
            if (member instanceof Constructor) {
                return handle.type().changeReturnType(void.class);
            }
            return Modifier.isStatic(member.getModifiers()) ? handle.type() : handle.type().dropParameterTypes(0, 1);
        }

        @Override
        public <T extends Member> T reflectAs(Class<T> expected, Lookup lookup) {
            return expected.cast(lookup.revealDirect(handle) == null ? null : member);
        }

        @Override
        public int getModifiers() {
            return member.getModifiers();
        }

        @Override
        public String toString() {
            return MethodHandleInfo.toString(getReferenceKind(), getDeclaringClass(), getName(), getMethodType());
        }
    }

    private static final class OfMethod extends OfMember {
        private final Method method;
        private final Class<?> receiver;
        private final boolean isSpecial;

        OfMethod(Method method, Class<?> receiver, boolean isSpecial) {
            super(typeOf(method, receiver), method);
            this.isSpecial = isSpecial;
            this.method = method;
            this.receiver = Modifier.isStatic(method.getModifiers()) ? null : receiver;
        }

        private static MethodType typeOf(Method method, Class<?> receiver) {
            MethodType type = MethodType.methodType(method.getReturnType(), method.getParameterTypes());
            return Modifier.isStatic(method.getModifiers()) ? type : type.insertParameterTypes(0, receiver);
        }

        @Override
        int referenceKind() {
            boolean isInterface = method.getDeclaringClass().isInterface();
            return receiver == null ? MethodHandleInfo.REF_invokeStatic
                    : isSpecial ? MethodHandleInfo.REF_invokeSpecial
                    : isInterface ? MethodHandleInfo.REF_invokeInterface : MethodHandleInfo.REF_invokeVirtual;
        }

        @Override
        Object call(Object[] args) throws Throwable {
            Object object = null;
            if (receiver != null) {
                object = Objects.requireNonNull(args[0]);
                args = Arrays.copyOfRange(args, 1, args.length);
            }
            try {
                return isSpecial ? MethodMethods.invokeExactly(method, object, args) : method.invoke(object, args);
            } catch (InvocationTargetException e) {
                throw e.getCause();
            }
        }
    }

    private static final class OfConstructor extends OfMember {
        private final Constructor<?> constructor;

        OfConstructor(Constructor<?> constructor) {
            super(MethodType.methodType(constructor.getDeclaringClass(), constructor.getParameterTypes()), constructor);
            this.constructor = constructor;
        }

        @Override
        int referenceKind() {
            return MethodHandleInfo.REF_newInvokeSpecial;
        }

        @Override
        Object call(Object[] args) throws Throwable {
            try {
                return constructor.newInstance(args);
            } catch (InstantiationException e) {
                throw new InstantiationException(constructor.getDeclaringClass().getName());
            } catch (InvocationTargetException e) {
                throw e.getCause();
            }
        }
    }

    private static final class OfField extends OfMember {
        private final Field field;
        private final boolean isSetter;
        private final boolean isStatic;

        OfField(Field field, Class<?> receiver, boolean isSetter) {
            super(typeOf(field, receiver, isSetter), field);
            this.field = field;
            this.isSetter = isSetter;
            this.isStatic = Modifier.isStatic(field.getModifiers());
        }

        private static MethodType typeOf(Field field, Class<?> receiver, boolean isSetter) {
            MethodType type = isSetter
                    ? MethodType.methodType(void.class, field.getType()) : MethodType.methodType(field.getType());
            return Modifier.isStatic(field.getModifiers()) ? type : type.insertParameterTypes(0, receiver);
        }

        @Override
        int referenceKind() {
            return isSetter
                    ? isStatic ? MethodHandleInfo.REF_putStatic : MethodHandleInfo.REF_putField
                    : isStatic ? MethodHandleInfo.REF_getStatic : MethodHandleInfo.REF_getField;
        }

        @Override
        Object call(Object[] args) throws Throwable {
            Object object = isStatic ? null : Objects.requireNonNull(args[0]);
            if (!isSetter) {
                return field.get(object);
            }
            field.set(object, args[isStatic ? 0 : 1]);
            return null;
        }
    }

    public static VarHandle memorySegmentViewVarHandle(Object layout) {
        throw new UnsupportedOperationException(
                "MethodHandles.memorySegmentViewVarHandle is not supported (java.lang.foreign is a preview API)");
    }

    public static MethodHandle varHandleExactInvoker(VarHandle.AccessMode accessMode, MethodType type) {
        throw new UnsupportedOperationException("MethodHandles.varHandleExactInvoker is not supported");
    }

    public static MethodHandle varHandleInvoker(VarHandle.AccessMode accessMode, MethodType type) {
        throw new UnsupportedOperationException("MethodHandles.varHandleInvoker is not supported");
    }

    private static VarHandle unsupportedVarHandle(String method) {
        throw new UnsupportedOperationException("MethodHandles." + method + " is not supported");
    }

    public static VarHandle filterValue(VarHandle target, MethodHandle filterToTarget, MethodHandle filterFromTarget) {
        throw new UnsupportedOperationException("MethodHandles.filterValue is not supported");
    }

    public static VarHandle filterCoordinates(VarHandle target, int pos, MethodHandle... filters) {
        throw new UnsupportedOperationException("MethodHandles.filterCoordinates is not supported");
    }

    public static VarHandle insertCoordinates(VarHandle target, int pos, Object... values) {
        throw new UnsupportedOperationException("MethodHandles.insertCoordinates is not supported");
    }

    public static VarHandle permuteCoordinates(VarHandle target, List<Class<?>> newCoordinates, int... reorder) {
        throw new UnsupportedOperationException("MethodHandles.permuteCoordinates is not supported");
    }

    public static VarHandle collectCoordinates(VarHandle target, int pos, MethodHandle filter) {
        throw new UnsupportedOperationException("MethodHandles.collectCoordinates is not supported");
    }

    public static VarHandle dropCoordinates(VarHandle target, int pos, Class<?>... valueTypes) {
        throw new UnsupportedOperationException("MethodHandles.dropCoordinates is not supported");
    }

    private static List<Class<?>> parameterList(MethodHandle handle) {
        return Arrays.asList(handle.type().ptypes());
    }

    private static boolean effectivelyIdenticalParameters(MethodHandle handle, int skip, List<Class<?>> full) {
        List<Class<?>> actual = parameterList(handle);
        if (skip > actual.size() || actual.size() - skip > full.size()) {
            return false;
        }
        List<Class<?>> mine = actual.subList(skip, actual.size());
        return mine.equals(full.subList(0, mine.size()));
    }

    private static List<Class<?>> longestParameterList(List<MethodHandle> handles, int skip) {
        List<Class<?>> longest = List.of();
        for (MethodHandle handle : handles) {
            if (handle == null) {
                continue;
            }
            List<Class<?>> params = parameterList(handle);
            if (params.size() > skip && params.size() - skip > longest.size()) {
                longest = new ArrayList<>(params.subList(skip, params.size()));
            }
        }
        return longest;
    }

    private static List<Class<?>> commonSuffix(
            List<MethodHandle> init, List<MethodHandle> step, List<MethodHandle> pred,
            List<MethodHandle> fini, int prefixSize) {
        List<MethodHandle> clauses = new ArrayList<>(step);
        clauses.addAll(pred);
        clauses.addAll(fini);
        List<Class<?>> first = longestParameterList(clauses, prefixSize);
        List<Class<?>> second = longestParameterList(init, 0);
        return first.size() >= second.size() ? first : second;
    }

    private static List<MethodHandle> fillParameterTypes(List<MethodHandle> handles, List<Class<?>> target) {
        List<MethodHandle> out = new ArrayList<>();
        for (MethodHandle handle : handles) {
            int count = handle.type().parameterCount();
            out.add(count < target.size()
                    ? dropArguments(handle, count, target.subList(count, target.size())) : handle);
        }
        return out;
    }

    private static List<MethodHandle> fixedArities(List<MethodHandle> handles) {
        List<MethodHandle> out = new ArrayList<>();
        for (MethodHandle handle : handles) {
            out.add(handle.asFixedArity());
        }
        return out;
    }

    private static MethodHandle identityOrVoid(Class<?> type) {
        return type == void.class ? empty(MethodType.methodType(void.class)) : identity(type);
    }

    private static Object[] concatenate(Object[] first, Object[] second) {
        Object[] all = new Object[first.length + second.length];
        System.arraycopy(first, 0, all, 0, first.length);
        System.arraycopy(second, 0, all, first.length, second.length);
        return all;
    }

    public static MethodHandle loop(MethodHandle[]... clauses) {
        if (clauses == null || clauses.length == 0) {
            throw new IllegalArgumentException("null or no clauses passed");
        }
        List<MethodHandle> init = new ArrayList<>();
        List<MethodHandle> step = new ArrayList<>();
        List<MethodHandle> pred = new ArrayList<>();
        List<MethodHandle> fini = new ArrayList<>();
        for (MethodHandle[] clause : clauses) {
            if (clause == null) {
                throw new IllegalArgumentException("null clauses are not allowed");
            }
            if (clause.length > 4) {
                throw new IllegalArgumentException(
                        "All loop clauses must be represented as MethodHandle arrays with at most 4 elements.");
            }
            boolean any = false;
            for (MethodHandle handle : clause) {
                if (handle != null) {
                    any = true;
                    break;
                }
            }
            if (!any) {
                continue;
            }
            init.add(clause[0]);
            step.add(clause.length <= 1 ? null : clause[1]);
            pred.add(clause.length <= 2 ? null : clause[2]);
            fini.add(clause.length <= 3 ? null : clause[3]);
        }
        if (init.isEmpty()) {
            throw new IllegalArgumentException("null or no clauses passed");
        }
        List<Class<?>> prefix = new ArrayList<>();
        for (int i = 0; i < init.size(); i++) {
            MethodHandle in = init.get(i);
            MethodHandle st = step.get(i);
            if (in == null && st == null) {
                prefix.add(void.class);
            } else if (in != null && st != null) {
                if (in.type().returnType() != st.type().returnType()) {
                    throw new IllegalArgumentException("clause " + i + ": init and step return types differ");
                }
                prefix.add(in.type().returnType());
            } else {
                prefix.add(in != null ? in.type().returnType() : st.type().returnType());
            }
        }
        List<Class<?>> commonPrefix = new ArrayList<>();
        for (Class<?> type : prefix) {
            if (type != void.class) {
                commonPrefix.add(type);
            }
        }
        List<Class<?>> suffix = commonSuffix(init, step, pred, fini, commonPrefix.size());
        for (MethodHandle handle : init) {
            if (handle != null && !effectivelyIdenticalParameters(handle, 0, suffix)) {
                throw new IllegalArgumentException("init parameter types do not match: " + handle + ", " + suffix);
            }
        }
        Class<?> returnType = void.class;
        boolean haveFinalizer = false;
        for (MethodHandle handle : fini) {
            if (handle == null) {
                continue;
            }
            if (!haveFinalizer) {
                returnType = handle.type().returnType();
                haveFinalizer = true;
            } else if (handle.type().returnType() != returnType) {
                throw new IllegalArgumentException("finalizer return types differ");
            }
        }
        boolean havePredicate = false;
        for (MethodHandle handle : pred) {
            if (handle != null) {
                havePredicate = true;
                if (handle.type().returnType() != boolean.class) {
                    throw new IllegalArgumentException("predicates must have boolean return type");
                }
            }
        }
        if (!havePredicate) {
            throw new IllegalArgumentException("no predicate found");
        }
        List<Class<?>> sequence = new ArrayList<>(commonPrefix);
        sequence.addAll(suffix);
        for (List<MethodHandle> group : List.of(step, pred, fini)) {
            for (MethodHandle handle : group) {
                if (handle != null && !effectivelyIdenticalParameters(handle, 0, sequence)) {
                    throw new IllegalArgumentException("parameter types do not match: " + handle + ", " + sequence);
                }
            }
        }
        List<MethodHandle> finalInit = new ArrayList<>();
        List<MethodHandle> finalStep = new ArrayList<>();
        List<MethodHandle> finalPred = new ArrayList<>();
        List<MethodHandle> finalFini = new ArrayList<>();
        for (int i = 0; i < init.size(); i++) {
            Class<?> type = prefix.get(i);
            MethodHandle in = init.get(i);
            MethodHandle st = step.get(i);
            MethodHandle pr = pred.get(i);
            MethodHandle fn = fini.get(i);
            finalInit.add(in != null ? in : empty(MethodType.methodType(type, suffix.toArray(new Class<?>[0]))));
            finalStep.add(st != null ? st
                    : dropArgumentsToMatch(identityOrVoid(type), 0, sequence, i));
            finalPred.add(pr != null ? pr : dropArguments(constant(boolean.class, true), 0, sequence));
            finalFini.add(fn != null ? fn
                    : empty(MethodType.methodType(returnType, sequence.toArray(new Class<?>[0]))));
        }
        List<MethodHandle> fInit = fixedArities(fillParameterTypes(finalInit, suffix));
        List<MethodHandle> fStep = fixedArities(fillParameterTypes(finalStep, sequence));
        List<MethodHandle> fPred = fixedArities(fillParameterTypes(finalPred, sequence));
        List<MethodHandle> fFini = fixedArities(fillParameterTypes(finalFini, sequence));
        int finalizerAt = -1;
        for (int i = 0; i < fini.size(); i++) {
            if (fini.get(i) != null) {
                finalizerAt = i;
                break;
            }
        }
        final int chosenFinalizer = finalizerAt;
        final Class<?> resultType = returnType;
        MethodType loopType = MethodType.methodType(returnType, suffix.toArray(new Class<?>[0]));
        return new Combined(loopType) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object[] vars = new Object[fInit.size()];
                for (int i = 0; i < vars.length; i++) {
                    vars[i] = fInit.get(i).call(args.clone());
                }
                while (true) {
                    Object[] state = concatenate(vars, args);
                    boolean keepGoing = true;
                    for (int i = 0; i < vars.length; i++) {
                        if (!((Boolean) fPred.get(i).call(state.clone()))) {
                            keepGoing = false;
                            break;
                        }
                    }
                    if (!keepGoing) {
                        break;
                    }
                    for (int i = 0; i < vars.length; i++) {
                        state = concatenate(vars, args);
                        vars[i] = fStep.get(i).call(state);
                    }
                }
                Object[] state = concatenate(vars, args);
                if (chosenFinalizer >= 0) {
                    return fFini.get(chosenFinalizer).call(state);
                }
                return resultType == void.class ? null
                        : resultType.isPrimitive() ? Wrapper.forPrimitiveType(resultType).zero() : null;
            }
        };
    }

    public static MethodHandle iteratedLoop(MethodHandle iterator, MethodHandle init, MethodHandle body) {
        Objects.requireNonNull(body);
        MethodType bodyType = body.type();
        Class<?> returnType = bodyType.returnType();
        List<Class<?>> bodyParams = parameterList(body);
        int valueCount = returnType == void.class ? 0 : 1;
        if (valueCount == 1 && (bodyParams.isEmpty() || bodyParams.get(0) != returnType)) {
            throw new IllegalArgumentException("body function must accept its return type first: " + bodyType);
        }
        if (bodyParams.size() <= valueCount) {
            throw new IllegalArgumentException("body function must accept the iterated element type: " + bodyType);
        }
        List<Class<?>> external = new ArrayList<>(bodyParams.subList(valueCount + 1, bodyParams.size()));
        if (iterator != null) {
            MethodType iteratorType = iterator.type();
            if (!Iterator.class.isAssignableFrom(iteratorType.returnType())) {
                throw new IllegalArgumentException("iteratedLoop first argument must have Iterator return type");
            }
            if (external.isEmpty()) {
                external = new ArrayList<>(parameterList(iterator));
            }
            if (!effectivelyIdenticalParameters(iterator, 0, external)) {
                throw new IllegalArgumentException("iterator parameters do not match: " + iteratorType + ", " + external);
            }
        } else {
            if (external.isEmpty()) {
                external = new ArrayList<>(List.of(Iterable.class));
            } else if (!Iterable.class.isAssignableFrom(external.get(0))) {
                throw new IllegalArgumentException(
                        "inferred first loop argument must inherit from Iterable: " + external.get(0));
            }
        }
        if (init != null) {
            if (init.type().returnType() != returnType || !effectivelyIdenticalParameters(init, 0, external)) {
                throw new IllegalArgumentException("loop initializer does not match: " + init.type());
            }
        }
        final List<Class<?>> externalParams = external;
        final MethodHandle startIterator = iterator;
        final MethodHandle initializer = init;
        final MethodHandle loopBody = body;
        final int bodyExternalCount = bodyParams.size() - valueCount - 1;
        final int initParams = init == null ? 0 : init.type().parameterCount();
        final int iteratorParams = iterator == null ? external.size() : iterator.type().parameterCount();
        return new Combined(MethodType.methodType(returnType, externalParams.toArray(new Class<?>[0]))) {
            @Override
            Object call(Object[] args) throws Throwable {
                Iterator<?> it;
                if (startIterator != null) {
                    it = (Iterator<?>) startIterator.call(Arrays.copyOf(args, iteratorParams));
                } else {
                    it = ((Iterable<?>) args[0]).iterator();
                }
                Object value = initializer != null ? initializer.call(Arrays.copyOf(args, initParams))
                        : returnType == void.class ? null
                        : returnType.isPrimitive() ? Wrapper.forPrimitiveType(returnType).zero() : null;
                while (it != null && it.hasNext()) {
                    Object element = it.next();
                    Object[] bodyArgs = returnType == void.class
                            ? concatenate(new Object[] {element}, Arrays.copyOf(args, bodyExternalCount))
                            : concatenate(new Object[] {value, element}, Arrays.copyOf(args, bodyExternalCount));
                    if (returnType == void.class) {
                        loopBody.call(bodyArgs);
                    } else {
                        value = loopBody.call(bodyArgs);
                    }
                }
                return value;
            }
        };
    }

    // Handles that combine others.

    public static MethodHandle constant(Class<?> type, Object value) {
        if (type == void.class) {
            throw new IllegalArgumentException("void type");
        }
        Object kept = type.isPrimitive()
                ? MethodHandle.widened(Objects.requireNonNull(value), Wrapper.forPrimitiveType(type)) : type.cast(value);
        return new Combined(MethodType.methodType(type)) {
            @Override
            Object call(Object[] args) {
                return kept;
            }
        };
    }

    public static MethodHandle identity(Class<?> type) {
        if (type == void.class) {
            throw new IllegalArgumentException("void type");
        }
        return new Combined(MethodType.methodType(type, type)) {
            @Override
            Object call(Object[] args) {
                return args[0];
            }
        };
    }

    public static MethodHandle zero(Class<?> type) {
        return empty(MethodType.methodType(type));
    }

    public static MethodHandle empty(MethodType type) {
        Object zero = type.returnType().isPrimitive() && type.returnType() != void.class
                ? Wrapper.forPrimitiveType(type.returnType()).zero() : null;
        return new Combined(type) {
            @Override
            Object call(Object[] args) {
                return zero;
            }
        };
    }

    public static MethodHandle throwException(Class<?> returnType, Class<? extends Throwable> exType) {
        if (!Throwable.class.isAssignableFrom(exType)) {
            throw new ClassCastException(exType.getName());
        }
        return new Combined(MethodType.methodType(returnType, exType)) {
            @Override
            Object call(Object[] args) throws Throwable {
                throw (Throwable) Objects.requireNonNull(args[0]);
            }
        };
    }

    public static MethodHandle explicitCastArguments(MethodHandle target, MethodType newType) {
        MethodType old = target.type();
        if (old == newType) {
            return target;
        }
        if (old.parameterCount() != newType.parameterCount()) {
            throw new WrongMethodTypeException("cannot explicitly cast " + target + " to " + newType);
        }
        return new MethodHandle.Converted(target.asFixedArity(), newType, true);
    }

    public static MethodHandle insertArguments(MethodHandle target, int pos, Object... values) {
        MethodType type = target.type();
        int count = values.length;
        if (type.parameterCount() < count) {
            throw new IllegalArgumentException("too many values to insert");
        }
        if (pos < 0 || pos + count > type.parameterCount()) {
            throw new IllegalArgumentException("no argument type to append");
        }
        Object[] bound = values.clone();
        for (int i = 0; i < count; i++) {
            Class<?> wanted = type.parameterType(pos + i);
            bound[i] = wanted.isPrimitive()
                    ? MethodHandle.widened(Objects.requireNonNull(bound[i]), Wrapper.forPrimitiveType(wanted)) : wanted.cast(bound[i]);
        }
        return new Combined(type.dropParameterTypes(pos, pos + count)) {
            @Override
            Object call(Object[] args) throws Throwable {
                return target.call(replaced(args, pos, 0, bound));
            }
        };
    }

    /** The arguments with others in the place of <code>count</code> ones. */
    private static Object[] replaced(Object[] args, int pos, int count, Object... others) {
        Object[] all = new Object[args.length - count + others.length];
        System.arraycopy(args, 0, all, 0, pos);
        System.arraycopy(others, 0, all, pos, others.length);
        System.arraycopy(args, pos + count, all, pos + others.length, args.length - pos - count);
        return all;
    }

    public static MethodHandle dropArguments(MethodHandle target, int pos, Class<?>... valueTypes) {
        MethodType type = target.type();
        int count = valueTypes.length;
        if (pos < 0 || pos > type.parameterCount()) {
            throw new IllegalArgumentException("no argument type to append");
        }
        if (count == 0) {
            return target;
        }
        return new Combined(type.insertParameterTypes(pos, valueTypes)) {
            @Override
            Object call(Object[] args) throws Throwable {
                return target.call(replaced(args, pos, count));
            }
        };
    }

    public static MethodHandle dropArguments(MethodHandle target, int pos, List<Class<?>> valueTypes) {
        return dropArguments(target, pos, valueTypes.toArray(new Class<?>[0]));
    }

    public static MethodHandle dropArgumentsToMatch(MethodHandle target, int skip, List<Class<?>> newTypes, int pos) {
        List<Class<?>> old = target.type().parameterList();
        if (skip < 0 || skip > old.size()) {
            throw new IllegalArgumentException("illegal skip: " + skip + ", " + target);
        }
        List<Class<?>> kept = old.subList(skip, old.size());
        if (pos < 0 || pos > newTypes.size()) {
            throw new IllegalArgumentException("illegal pos: " + pos + ", " + newTypes);
        }
        if (newTypes.size() < pos + kept.size() || !newTypes.subList(pos, pos + kept.size()).equals(kept)) {
            throw new IllegalArgumentException("argument lists do not match: " + kept + ", " + newTypes);
        }
        MethodHandle after = dropArguments(target, old.size(), newTypes.subList(pos + kept.size(), newTypes.size()));
        return dropArguments(after, skip, newTypes.subList(0, pos));
    }

    public static MethodHandle dropReturn(MethodHandle target) {
        if (target.type().returnType() == void.class) {
            return target;
        }
        return new Combined(target.type().changeReturnType(void.class)) {
            @Override
            Object call(Object[] args) throws Throwable {
                target.call(args);
                return null;
            }
        };
    }

    public static MethodHandle permuteArguments(MethodHandle target, MethodType newType, int... reorder) {
        MethodType type = target.type();
        int[] order = reorder.clone();
        if (type.returnType() != newType.returnType() || order.length != type.parameterCount()) {
            throw new IllegalArgumentException("bad reorder array: " + Arrays.toString(order));
        }
        for (int i = 0; i < order.length; i++) {
            if (order[i] < 0 || order[i] >= newType.parameterCount()) {
                throw new IllegalArgumentException("index is out of bounds for new type: " + order[i] + ", " + newType);
            }
            if (newType.parameterType(order[i]) != type.parameterType(i)) {
                throw new IllegalArgumentException("parameter types do not match after reorder: " + type + ", " + newType);
            }
        }
        return new Combined(newType) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object[] all = new Object[order.length];
                for (int i = 0; i < all.length; i++) {
                    all[i] = args[order[i]];
                }
                return target.call(all);
            }
        };
    }

    public static MethodHandle filterArguments(MethodHandle target, int pos, MethodHandle... filters) {
        MethodType type = target.type();
        if (pos < 0 || pos + filters.length > type.parameterCount()) {
            throw new IllegalArgumentException("too many filters");
        }
        MethodHandle[] all = filters.clone();
        for (int i = 0; i < all.length; i++) {
            if (all[i] == null) {
                continue;
            }
            MethodType filter = all[i].type();
            if (filter.parameterCount() != 1 || filter.returnType() != type.parameterType(pos + i)) {
                throw new IllegalArgumentException("target and filter types do not match: " + target.type() + ", " + filter);
            }
            type = type.changeParameterType(pos + i, filter.parameterType(0));
        }
        return new Combined(type) {
            @Override
            Object call(Object[] args) throws Throwable {
                for (int i = all.length - 1; i >= 0; i--) {
                    if (all[i] != null) {
                        args[pos + i] = all[i].call(new Object[] {args[pos + i]});
                    }
                }
                return target.call(args);
            }
        };
    }

    public static MethodHandle collectArguments(MethodHandle target, int pos, MethodHandle filter) {
        MethodType type = target.type();
        MethodType inner = filter.type();
        boolean isVoid = inner.returnType() == void.class;
        if (pos < 0 || pos > type.parameterCount() || !isVoid && pos == type.parameterCount()
                || !isVoid && inner.returnType() != type.parameterType(pos)) {
            throw new IllegalArgumentException("target and filter types do not match: " + type + ", " + inner);
        }
        int count = inner.parameterCount();
        MethodType outer = (isVoid ? type : type.dropParameterTypes(pos, pos + 1)).insertParameterTypes(pos, inner.ptypes());
        return new Combined(outer) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object result = filter.call(Arrays.copyOfRange(args, pos, pos + count));
                return target.call(isVoid ? replaced(args, pos, count) : replaced(args, pos, count, result));
            }
        };
    }

    public static MethodHandle filterReturnValue(MethodHandle target, MethodHandle filter) {
        Class<?> result = target.type().returnType();
        boolean isVoid = result == void.class;
        if (filter.type().parameterCount() != (isVoid ? 0 : 1) || !isVoid && filter.type().parameterType(0) != result) {
            throw new IllegalArgumentException("target and filter types do not match: " + target.type() + ", " + filter.type());
        }
        return new Combined(target.type().changeReturnType(filter.type().returnType())) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object value = target.call(args);
                return filter.call(isVoid ? new Object[0] : new Object[] {value});
            }
        };
    }

    public static MethodHandle foldArguments(MethodHandle target, MethodHandle combiner) {
        return foldArguments(target, 0, combiner);
    }

    public static MethodHandle foldArguments(MethodHandle target, int pos, MethodHandle combiner) {
        MethodType type = target.type();
        MethodType inner = combiner.type();
        boolean isVoid = inner.returnType() == void.class;
        MethodType outer = isVoid || pos >= type.parameterCount() ? type : type.dropParameterTypes(pos, pos + 1);
        int count = inner.parameterCount();
        if (pos < 0 || !isVoid && (pos >= type.parameterCount() || type.parameterType(pos) != inner.returnType())
                || pos + count > outer.parameterCount()
                || !outer.parameterList().subList(pos, pos + count).equals(inner.parameterList())) {
            throw new IllegalArgumentException("target and combiner types must match: " + type + " != " + inner);
        }
        return new Combined(outer) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object result = combiner.call(Arrays.copyOfRange(args, pos, pos + count));
                return target.call(isVoid ? args : replaced(args, pos, 0, result));
            }
        };
    }

    private static Object[] first(Object[] args, MethodHandle taker) {
        return Arrays.copyOf(args, taker.type().parameterCount());
    }

    public static MethodHandle guardWithTest(MethodHandle test, MethodHandle target, MethodHandle fallback) {
        if (!target.type().equals(fallback.type())) {
            throw new IllegalArgumentException("target and fallback types must match: " + target.type() + " != " + fallback.type());
        }
        if (test.type().returnType() != boolean.class) {
            throw new IllegalArgumentException("guard type is not a predicate " + test.type());
        }
        checkLeading(target, test, 0, "target and test types must match: ");
        return new Combined(target.type()) {
            @Override
            Object call(Object[] args) throws Throwable {
                return ((Boolean) test.call(first(args, test)) ? target : fallback).call(args);
            }
        };
    }

    /** The other handle takes the first parameters of the target after <code>own</code> ones. */
    private static void checkLeading(MethodHandle target, MethodHandle other, int own, String message) {
        List<Class<?>> all = target.type().parameterList();
        List<Class<?>> some = other.type().parameterList();
        if (some.size() < own || some.size() - own > all.size() || !all.subList(0, some.size() - own).equals(some.subList(own, some.size()))) {
            throw new IllegalArgumentException(message + target.type() + " != " + other.type());
        }
    }

    public static MethodHandle catchException(
            MethodHandle target, Class<? extends Throwable> exType, MethodHandle handler) {
        if (!Throwable.class.isAssignableFrom(exType)) {
            throw new ClassCastException(exType.getName());
        }
        MethodType type = handler.type();
        if (type.parameterCount() < 1 || !type.parameterType(0).isAssignableFrom(exType)) {
            throw new IllegalArgumentException("handler does not accept exception type " + exType);
        }
        if (type.returnType() != target.type().returnType()) {
            throw new IllegalArgumentException("target and handler return types must match: " + target.type() + " != " + type);
        }
        checkLeading(target, handler, 1, "target and handler types must match: ");
        int count = type.parameterCount() - 1;
        return new Combined(target.type()) {
            @Override
            Object call(Object[] args) throws Throwable {
                try {
                    return target.call(args.clone());
                } catch (Throwable e) {
                    if (!exType.isInstance(e)) {
                        throw e;
                    }
                    return handler.call(replaced(Arrays.copyOf(args, count), 0, 0, e));
                }
            }
        };
    }

    public static MethodHandle tryFinally(MethodHandle target, MethodHandle cleanup) {
        boolean isVoid = target.type().returnType() == void.class;
        MethodType type = cleanup.type();
        if (type.returnType() != target.type().returnType()) {
            throw new IllegalArgumentException("target and return types must match: " + type.returnType() + " != " + target.type().returnType());
        }
        int own = isVoid ? 1 : 2;
        if (type.parameterCount() < own || type.parameterType(0) != Throwable.class
                || !isVoid && type.parameterType(1) != target.type().returnType()) {
            throw new IllegalArgumentException("cleanup first argument and Throwable must match: " + type);
        }
        checkLeading(target, cleanup, own, "cleanup parameters after (Throwable,result) and target parameter list prefix must match: ");
        int count = type.parameterCount() - own;
        Object zero = isVoid || !target.type().returnType().isPrimitive()
                ? null : Wrapper.forPrimitiveType(target.type().returnType()).zero();
        return new Combined(target.type()) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object result = zero;
                Throwable thrown = null;
                try {
                    result = target.call(args.clone());
                } catch (Throwable e) {
                    thrown = e;
                }
                Object[] rest = Arrays.copyOf(args, count);
                Object cleaned = cleanup.call(isVoid ? replaced(rest, 0, 0, thrown) : replaced(rest, 0, 0, thrown, result));
                if (thrown != null) {
                    throw thrown;
                }
                return cleaned;
            }
        };
    }

    public static MethodHandle tableSwitch(MethodHandle fallback, MethodHandle... targets) {
        MethodHandle[] cases = targets.clone();
        MethodType type = fallback.type();
        if (cases.length == 0) {
            throw new IllegalArgumentException("Not enough cases: []");
        }
        if (type.parameterCount() < 1 || type.parameterType(0) != int.class) {
            throw new IllegalArgumentException("Case actions must have int as leading parameter: " + type);
        }
        for (MethodHandle one : cases) {
            if (one.type() != type) {
                throw new IllegalArgumentException("Case actions must have the same type: " + Arrays.toString(cases));
            }
        }
        return new Combined(type) {
            @Override
            Object call(Object[] args) throws Throwable {
                int chosen = (Integer) args[0];
                return (chosen >= 0 && chosen < cases.length ? cases[chosen] : fallback).call(args);
            }
        };
    }

    public static MethodHandle exactInvoker(MethodType type) {
        return invoker(type, true);
    }

    public static MethodHandle invoker(MethodType type) {
        return invoker(type, false);
    }

    private static MethodHandle invoker(MethodType type, boolean exact) {
        return new Combined(type.insertParameterTypes(0, MethodHandle.class)) {
            @Override
            Object call(Object[] args) throws Throwable {
                MethodHandle target = (MethodHandle) Objects.requireNonNull(args[0]);
                if (exact && target.type() != type) {
                    throw new WrongMethodTypeException("handle's method type " + target.type() + " but found " + type);
                }
                return target.asType(type).call(replaced(args, 0, 1));
            }
        };
    }

    public static MethodHandle spreadInvoker(MethodType type, int leadingArgCount) {
        if (leadingArgCount < 0 || leadingArgCount > type.parameterCount()) {
            throw new IllegalArgumentException("bad argument count: " + leadingArgCount);
        }
        return invoker(type).asSpreader(Object[].class, type.parameterCount() - leadingArgCount);
    }

    public static MethodHandle arrayConstructor(Class<?> arrayClass) {
        Class<?> element = elementOf(arrayClass);
        return new Combined(MethodType.methodType(arrayClass, int.class)) {
            @Override
            Object call(Object[] args) {
                return Array.newInstance(element, (Integer) args[0]);
            }
        };
    }

    private static Class<?> elementOf(Class<?> arrayClass) {
        if (!arrayClass.isArray()) {
            throw new IllegalArgumentException("not an array type: " + arrayClass.getName());
        }
        return arrayClass.getComponentType();
    }

    public static MethodHandle arrayLength(Class<?> arrayClass) {
        elementOf(arrayClass);
        return new Combined(MethodType.methodType(int.class, arrayClass)) {
            @Override
            Object call(Object[] args) {
                return Array.getLength(args[0]);
            }
        };
    }

    public static MethodHandle arrayElementGetter(Class<?> arrayClass) {
        return new Combined(MethodType.methodType(elementOf(arrayClass), arrayClass, int.class)) {
            @Override
            Object call(Object[] args) {
                return Array.get(args[0], (Integer) args[1]);
            }
        };
    }

    public static MethodHandle arrayElementSetter(Class<?> arrayClass) {
        return new Combined(MethodType.methodType(void.class, arrayClass, int.class, elementOf(arrayClass))) {
            @Override
            Object call(Object[] args) {
                Class<?> element = args[0].getClass().getComponentType();
                if (!element.isPrimitive() && args[2] != null && !element.isInstance(args[2])) {
                    throw new ArrayStoreException(args[2].getClass().getName());
                }
                Array.set(args[0], (Integer) args[1], args[2]);
                return null;
            }
        };
    }

    private static MethodHandle arrayClone(Class<?> arrayClass) {
        return new Combined(MethodType.methodType(Object.class, arrayClass)) {
            @Override
            Object call(Object[] args) {
                int length = Array.getLength(args[0]);
                Object copy = Array.newInstance(args[0].getClass().getComponentType(), length);
                System.arraycopy(args[0], 0, copy, 0, length);
                return copy;
            }
        };
    }

    // Loops.

    public static MethodHandle whileLoop(MethodHandle init, MethodHandle pred, MethodHandle body) {
        return repeated(init, pred, body, true);
    }

    public static MethodHandle doWhileLoop(MethodHandle init, MethodHandle body, MethodHandle pred) {
        return repeated(init, pred, body, false);
    }

    /** The loop has a variable of the type of the body, which the body and the test take first. */
    private static MethodHandle repeated(MethodHandle init, MethodHandle pred, MethodHandle body, boolean testsFirst) {
        Class<?> result = body.type().returnType();
        boolean isVoid = result == void.class;
        MethodType type = isVoid ? body.type() : body.type().dropParameterTypes(0, 1).changeReturnType(result);
        if (!isVoid && body.type().parameterType(0) != result || pred.type().returnType() != boolean.class
                || init != null && init.type().returnType() != result) {
            throw new IllegalArgumentException("body function must match: " + body.type() + " != " + pred.type());
        }
        if (type.parameterCount() == 0 && init != null) {
            type = init.type();
        }
        Object zero = isVoid || !result.isPrimitive() ? null : Wrapper.forPrimitiveType(result).zero();
        return new Combined(type) {
            @Override
            Object call(Object[] args) throws Throwable {
                Object value = init == null ? zero : init.call(first(args, init));
                boolean goesOn = !testsFirst || (Boolean) pred.call(state(pred, value, args));
                while (goesOn) {
                    value = body.call(state(body, value, args));
                    goesOn = (Boolean) pred.call(state(pred, value, args));
                }
                return isVoid ? null : value;
            }

            private Object[] state(MethodHandle taker, Object value, Object[] args) {
                return first(isVoid ? args : replaced(args, 0, 0, value), taker);
            }
        };
    }

    public static MethodHandle countedLoop(MethodHandle iterations, MethodHandle init, MethodHandle body) {
        return countedLoop(empty(iterations.type()), iterations, init, body);
    }

    public static MethodHandle countedLoop(MethodHandle start, MethodHandle end, MethodHandle init, MethodHandle body) {
        Class<?> result = body.type().returnType();
        boolean isVoid = result == void.class;
        int own = isVoid ? 1 : 2;
        if (body.type().parameterCount() < own || body.type().parameterType(own - 1) != int.class
                || start.type().returnType() != int.class || end.type().returnType() != int.class) {
            throw new IllegalArgumentException("start/end must return int: " + start.type() + ", " + end.type());
        }
        MethodType type = body.type().dropParameterTypes(0, own);
        if (type.parameterCount() == 0) {
            type = end.type().changeReturnType(result);
        }
        Object zero = isVoid || !result.isPrimitive() ? null : Wrapper.forPrimitiveType(result).zero();
        return new Combined(type) {
            @Override
            Object call(Object[] args) throws Throwable {
                int from = (Integer) start.call(first(args, start));
                int to = (Integer) end.call(first(args, end));
                Object value = init == null ? zero : init.call(first(args, init));
                for (int i = from; i < to; i++) {
                    value = body.call(first(isVoid ? replaced(args, 0, 0, i) : replaced(args, 0, 0, value, i), body));
                }
                return isVoid ? null : value;
            }
        };
    }
}
