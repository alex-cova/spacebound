"""Compares the answers of two JVM runs and a native run of one group of calls.

Usage: compare.py GROUP ONCE JVM NATIVE DIFFERENCES
"""
import sys


def read(path):
    answers, member = {}, ""
    with open(path, encoding="utf-8", errors="replace") as lines:
        for line in lines:
            line = line.rstrip("\n")
            if line.startswith("# "):
                member = line[2:]
            else:
                number, _, answer = line.partition(" ")
                answers[number] = (member, answer)
    return answers


group, once, jvm, native, known = sys.argv[1], read(sys.argv[2]), read(sys.argv[3]), read(sys.argv[4]), {}
with open(sys.argv[5], encoding="utf-8") as lines:
    for line in lines:
        if line.strip() and not line.startswith("#"):
            member, _, reason = line.strip().partition(": ")
            known[member] = reason

stable = {number: answer for number, answer in jvm.items() if once.get(number) == answer}
differing = {}
for number, (member, answer) in stable.items():
    got = native.get(number, (member, "no answer"))[1]
    if got != answer:
        differing.setdefault(member, []).append((number, answer, got))
members = {member for member, _ in stable.values()}
expected = [member for member in differing if member in known]
unexpected = [member for member in differing if member not in known]
# Not where a call was left out: that one can be the call that differs.
left_out = {member for number, (member, _) in jvm.items() if number not in stable}
fixed = [member for member in known if member in members - left_out and member not in differing]

print(
    f"{'FAIL' if unexpected or fixed else 'ok'}   {group}: {len(stable)} calls of {len(members)} members, "
    f"{len(unexpected)} members differ, {len(expected)} more as listed, "
    f"{len(jvm) - len(stable)} calls left out because the JVM's answer changes"
)
for member in unexpected[:40]:
    print(member)
    for number, answer, got in differing[member][:2]:
        print(f"    {number} JVM:    {answer[:200]}\n    {number} native: {got[:200]}")
for member in fixed:
    print(f"same as the JVM now, so remove it from differences.txt: {member}")
sys.exit(1 if unexpected or fixed else 0)
