// Objects of every size class that `--inline-alloc` takes from the thread's
// run, and two that are too large for it. A new one is all zeros, one that is
// kept stays as it was filled while others come and go, and an allocation over
// the heap limit throws before the constructor. Runs the same with and without
// the option; `check-gc.sh` builds it with it.
public class InlineAlloc {
    abstract static class Made {
        abstract boolean zero();
        abstract void fill(long stamp);
        abstract boolean holds(long stamp);
    }

    static final class F0 extends Made {
        boolean zero() { return true; }
        void fill(long stamp) {
        }
        boolean holds(long stamp) { return true; }
    }
    static final class F1 extends Made {
        long f0;
        boolean zero() { return f0 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
        }
        boolean holds(long stamp) { return f0 == stamp + 0; }
    }
    static final class F2 extends Made {
        long f0;
        Object f1;
        boolean zero() { return f0 == 0 && f1 == null; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this; }
    }
    static final class F3 extends Made {
        long f0;
        Object f1;
        long f2;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2; }
    }
    static final class F4 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this; }
    }
    static final class F5 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4; }
    }
    static final class F6 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this; }
    }
    static final class F7 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6; }
    }
    static final class F9 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8; }
    }
    static final class F11 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10; }
    }
    static final class F13 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12; }
    }
    static final class F15 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14; }
    }
    static final class F17 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16; }
    }
    static final class F19 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18; }
    }
    static final class F21 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        Object f19;
        long f20;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0 && f19 == null && f20 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
            f19 = this;
            f20 = stamp + 20;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18 && f19 == this && f20 == stamp + 20; }
    }
    static final class F23 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        Object f19;
        long f20;
        Object f21;
        long f22;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0 && f19 == null && f20 == 0 && f21 == null && f22 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
            f19 = this;
            f20 = stamp + 20;
            f21 = this;
            f22 = stamp + 22;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18 && f19 == this && f20 == stamp + 20 && f21 == this && f22 == stamp + 22; }
    }
    static final class F25 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        Object f19;
        long f20;
        Object f21;
        long f22;
        Object f23;
        long f24;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0 && f19 == null && f20 == 0 && f21 == null && f22 == 0 && f23 == null && f24 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
            f19 = this;
            f20 = stamp + 20;
            f21 = this;
            f22 = stamp + 22;
            f23 = this;
            f24 = stamp + 24;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18 && f19 == this && f20 == stamp + 20 && f21 == this && f22 == stamp + 22 && f23 == this && f24 == stamp + 24; }
    }
    static final class F27 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        Object f19;
        long f20;
        Object f21;
        long f22;
        Object f23;
        long f24;
        Object f25;
        long f26;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0 && f19 == null && f20 == 0 && f21 == null && f22 == 0 && f23 == null && f24 == 0 && f25 == null && f26 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
            f19 = this;
            f20 = stamp + 20;
            f21 = this;
            f22 = stamp + 22;
            f23 = this;
            f24 = stamp + 24;
            f25 = this;
            f26 = stamp + 26;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18 && f19 == this && f20 == stamp + 20 && f21 == this && f22 == stamp + 22 && f23 == this && f24 == stamp + 24 && f25 == this && f26 == stamp + 26; }
    }
    static final class F29 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        Object f19;
        long f20;
        Object f21;
        long f22;
        Object f23;
        long f24;
        Object f25;
        long f26;
        Object f27;
        long f28;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0 && f19 == null && f20 == 0 && f21 == null && f22 == 0 && f23 == null && f24 == 0 && f25 == null && f26 == 0 && f27 == null && f28 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
            f19 = this;
            f20 = stamp + 20;
            f21 = this;
            f22 = stamp + 22;
            f23 = this;
            f24 = stamp + 24;
            f25 = this;
            f26 = stamp + 26;
            f27 = this;
            f28 = stamp + 28;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18 && f19 == this && f20 == stamp + 20 && f21 == this && f22 == stamp + 22 && f23 == this && f24 == stamp + 24 && f25 == this && f26 == stamp + 26 && f27 == this && f28 == stamp + 28; }
    }
    static final class F31 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        Object f19;
        long f20;
        Object f21;
        long f22;
        Object f23;
        long f24;
        Object f25;
        long f26;
        Object f27;
        long f28;
        Object f29;
        long f30;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0 && f19 == null && f20 == 0 && f21 == null && f22 == 0 && f23 == null && f24 == 0 && f25 == null && f26 == 0 && f27 == null && f28 == 0 && f29 == null && f30 == 0; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
            f19 = this;
            f20 = stamp + 20;
            f21 = this;
            f22 = stamp + 22;
            f23 = this;
            f24 = stamp + 24;
            f25 = this;
            f26 = stamp + 26;
            f27 = this;
            f28 = stamp + 28;
            f29 = this;
            f30 = stamp + 30;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18 && f19 == this && f20 == stamp + 20 && f21 == this && f22 == stamp + 22 && f23 == this && f24 == stamp + 24 && f25 == this && f26 == stamp + 26 && f27 == this && f28 == stamp + 28 && f29 == this && f30 == stamp + 30; }
    }
    static final class F32 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        Object f19;
        long f20;
        Object f21;
        long f22;
        Object f23;
        long f24;
        Object f25;
        long f26;
        Object f27;
        long f28;
        Object f29;
        long f30;
        Object f31;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0 && f19 == null && f20 == 0 && f21 == null && f22 == 0 && f23 == null && f24 == 0 && f25 == null && f26 == 0 && f27 == null && f28 == 0 && f29 == null && f30 == 0 && f31 == null; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
            f19 = this;
            f20 = stamp + 20;
            f21 = this;
            f22 = stamp + 22;
            f23 = this;
            f24 = stamp + 24;
            f25 = this;
            f26 = stamp + 26;
            f27 = this;
            f28 = stamp + 28;
            f29 = this;
            f30 = stamp + 30;
            f31 = this;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18 && f19 == this && f20 == stamp + 20 && f21 == this && f22 == stamp + 22 && f23 == this && f24 == stamp + 24 && f25 == this && f26 == stamp + 26 && f27 == this && f28 == stamp + 28 && f29 == this && f30 == stamp + 30 && f31 == this; }
    }
    static final class F40 extends Made {
        long f0;
        Object f1;
        long f2;
        Object f3;
        long f4;
        Object f5;
        long f6;
        Object f7;
        long f8;
        Object f9;
        long f10;
        Object f11;
        long f12;
        Object f13;
        long f14;
        Object f15;
        long f16;
        Object f17;
        long f18;
        Object f19;
        long f20;
        Object f21;
        long f22;
        Object f23;
        long f24;
        Object f25;
        long f26;
        Object f27;
        long f28;
        Object f29;
        long f30;
        Object f31;
        long f32;
        Object f33;
        long f34;
        Object f35;
        long f36;
        Object f37;
        long f38;
        Object f39;
        boolean zero() { return f0 == 0 && f1 == null && f2 == 0 && f3 == null && f4 == 0 && f5 == null && f6 == 0 && f7 == null && f8 == 0 && f9 == null && f10 == 0 && f11 == null && f12 == 0 && f13 == null && f14 == 0 && f15 == null && f16 == 0 && f17 == null && f18 == 0 && f19 == null && f20 == 0 && f21 == null && f22 == 0 && f23 == null && f24 == 0 && f25 == null && f26 == 0 && f27 == null && f28 == 0 && f29 == null && f30 == 0 && f31 == null && f32 == 0 && f33 == null && f34 == 0 && f35 == null && f36 == 0 && f37 == null && f38 == 0 && f39 == null; }
        void fill(long stamp) {
            f0 = stamp + 0;
            f1 = this;
            f2 = stamp + 2;
            f3 = this;
            f4 = stamp + 4;
            f5 = this;
            f6 = stamp + 6;
            f7 = this;
            f8 = stamp + 8;
            f9 = this;
            f10 = stamp + 10;
            f11 = this;
            f12 = stamp + 12;
            f13 = this;
            f14 = stamp + 14;
            f15 = this;
            f16 = stamp + 16;
            f17 = this;
            f18 = stamp + 18;
            f19 = this;
            f20 = stamp + 20;
            f21 = this;
            f22 = stamp + 22;
            f23 = this;
            f24 = stamp + 24;
            f25 = this;
            f26 = stamp + 26;
            f27 = this;
            f28 = stamp + 28;
            f29 = this;
            f30 = stamp + 30;
            f31 = this;
            f32 = stamp + 32;
            f33 = this;
            f34 = stamp + 34;
            f35 = this;
            f36 = stamp + 36;
            f37 = this;
            f38 = stamp + 38;
            f39 = this;
        }
        boolean holds(long stamp) { return f0 == stamp + 0 && f1 == this && f2 == stamp + 2 && f3 == this && f4 == stamp + 4 && f5 == this && f6 == stamp + 6 && f7 == this && f8 == stamp + 8 && f9 == this && f10 == stamp + 10 && f11 == this && f12 == stamp + 12 && f13 == this && f14 == stamp + 14 && f15 == this && f16 == stamp + 16 && f17 == this && f18 == stamp + 18 && f19 == this && f20 == stamp + 20 && f21 == this && f22 == stamp + 22 && f23 == this && f24 == stamp + 24 && f25 == this && f26 == stamp + 26 && f27 == this && f28 == stamp + 28 && f29 == this && f30 == stamp + 30 && f31 == this && f32 == stamp + 32 && f33 == this && f34 == stamp + 34 && f35 == this && f36 == stamp + 36 && f37 == this && f38 == stamp + 38 && f39 == this; }
    }

    static final int KINDS = 22;

    static Made make(int kind) {
        return switch (kind) {
            case 0 -> new F0();
            case 1 -> new F1();
            case 2 -> new F2();
            case 3 -> new F3();
            case 4 -> new F4();
            case 5 -> new F5();
            case 6 -> new F6();
            case 7 -> new F7();
            case 8 -> new F9();
            case 9 -> new F11();
            case 10 -> new F13();
            case 11 -> new F15();
            case 12 -> new F17();
            case 13 -> new F19();
            case 14 -> new F21();
            case 15 -> new F23();
            case 16 -> new F25();
            case 17 -> new F27();
            case 18 -> new F29();
            case 19 -> new F31();
            case 20 -> new F32();
            case 21 -> new F40();
            default -> throw new AssertionError(kind);
        };
    }

    static long churn(int thread, int rounds) {
        Made[] kept = new Made[512];
        long[] stamps = new long[512];
        long checked = 0;
        for (int i = 0; i < rounds; i++) {
            Made made = make((i + thread) % KINDS);
            if (!made.zero()) throw new AssertionError("not zeroed at " + i);
            long stamp = (long) i << 8 | thread;
            made.fill(stamp);
            if (i % 3 == 0) {
                int at = (i / 3) % kept.length;
                if (kept[at] != null) {
                    if (!kept[at].holds(stamps[at])) throw new AssertionError("changed at " + i);
                    checked++;
                }
                kept[at] = made;
                stamps[at] = stamp;
            }
        }
        return checked;
    }

    static int constructed;

    static final class Link {
        Link next;
        long a, b, c;

        Link(Link next) {
            this.next = next;
            constructed++;
        }
    }

    static void exhaust() {
        Link head = null;
        int made = 0;
        try {
            while (made < 1_000_000) {
                head = new Link(head);
                made++;
            }
        } catch (OutOfMemoryError e) {
            head = null;
            System.out.println("out of memory: " + e.getMessage() + ", constructors match " + (constructed == made));
            return;
        }
        System.out.println("made " + made + ", constructors match " + (constructed == made));
    }

    public static void main(String[] args) throws Exception {
        int rounds = args.length > 0 ? Integer.parseInt(args[0]) : 60_000;
        System.out.println("main " + churn(0, rounds));
        Thread[] threads = new Thread[4];
        long[] checked = new long[threads.length];
        for (int t = 0; t < threads.length; t++) {
            int id = t;
            threads[t] = new Thread(() -> checked[id] = churn(id + 1, rounds));
            threads[t].start();
        }
        for (Thread thread : threads) thread.join();
        for (long count : checked) System.out.println("thread " + count);
        exhaust();
    }
}
