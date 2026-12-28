package com.sun.security.auth.module;

import java.util.Arrays;

/** The user of the process. The native method of the JDK's class sets its fields. */
public class UnixSystem {
    protected String username;
    protected long uid;
    protected long gid;
    protected long[] groups;

    public UnixSystem() {
        username = name();
        if (username == null) {
            throw new RuntimeException("getpwuid_r error");
        }
        long[] ids = ids();
        uid = ids[0];
        gid = ids[1];
        groups = Arrays.copyOfRange(ids, 2, ids.length);
    }

    private static native String name();

    /** The user, the group, and all groups. */
    private static native long[] ids();

    public String getUsername() {
        return username;
    }

    public long getUid() {
        return uid;
    }

    public long getGid() {
        return gid;
    }

    public long[] getGroups() {
        return groups == null ? null : groups.clone();
    }
}
