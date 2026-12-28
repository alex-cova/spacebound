package java.util.regex;

import java.util.Map;

/** What <code>Matcher.toMatchResult</code> returns. */
final class Matcher$ImmutableMatchResult implements MatchResult {
    private final int[] starts;
    private final int[] ends;
    private final String[] groups;
    private final Map<String, Integer> names;

    Matcher$ImmutableMatchResult(Matcher matcher) {
        int count = matcher.groupCount() + 1;
        names = matcher.namedGroups();
        if (matcher.hasMatch()) {
            starts = new int[count];
            ends = new int[count];
            groups = new String[count];
            for (int i = 0; i < count; i++) {
                starts[i] = matcher.start(i);
                ends[i] = matcher.end(i);
                groups[i] = matcher.group(i);
            }
        } else {
            starts = null;
            ends = null;
            groups = new String[count];
        }
    }

    private int check(int group) {
        if (starts == null) {
            throw new IllegalStateException("No match found");
        }
        if (group < 0 || group >= groups.length) {
            throw new IndexOutOfBoundsException("No group " + group);
        }
        return group;
    }

    @Override
    public int start() {
        return start(0);
    }

    @Override
    public int start(int group) {
        return starts[check(group)];
    }

    @Override
    public int end() {
        return end(0);
    }

    @Override
    public int end(int group) {
        return ends[check(group)];
    }

    @Override
    public String group() {
        return group(0);
    }

    @Override
    public String group(int group) {
        return groups[check(group)];
    }

    @Override
    public int groupCount() {
        return groups.length - 1;
    }

    @Override
    public Map<String, Integer> namedGroups() {
        return names;
    }

    @Override
    public boolean hasMatch() {
        return starts != null;
    }
}
