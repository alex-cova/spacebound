#!/usr/bin/env python3
"""Give every method of java.base a status, with the evidence for it.

    scripts/java-base-inventory.py probe.json coverage... --out docs

scripts/java-base-inventory.sh makes both inputs and calls this. The probe is
the file that `spacebound jdk-inventory --probe --module java.base` writes.

A coverage file is what programs built with `spacebound build --coverage` write
to the file that SPACEBOUND_COVERAGE names: a line for each method that ran.
Use only those of suites that passed, because such a suite has compared the
output of its programs with the output of the JVM.

VERIFIED                ran natively in a passing suite
IMPLEMENTED_UNVERIFIED  a default build has it, but no suite has run it
MISSING                 a default build loads the class, not this method
BLOCKED                 no default build loads its class yet
WITHHELD                deliberately left out of the catalog (withheld package or replacement internals)
UNSUPPORTED_BY_DESIGN   of no use in a program compiled ahead of time
ABSTRACT                has no code; counted apart

A class is PARTIAL when its methods have more than one of these.
"""
import argparse
import collections
import json
import pathlib
import re
import struct

BY_DESIGN = [
    (r"jdk/internal/(org/objectweb/asm|classfile)/", "writes class files, and there is no JVM to load them"),
    (r"java/lang/invoke/(LambdaForm|BoundMethodHandle|InvokerBytecodeGenerator|ClassSpecializer|GenerateJLIClassesHelper|"
     r"InnerClassLambdaMetafactory|StringConcatFactory|LambdaMetafactory|AbstractValidatingLambdaMetafactory|TypeConvertingMethodAdapter|"
     r"MethodHandleProxies|ProxyClassesDumper|Invokers|MethodHandleNatives|DirectMethodHandle|DelegatingMethodHandle|MethodHandleImpl|"
     r"MemberName|ResolvedMethodName|VarHandles?|VarHandleGuards|VarHandle[A-Z]\w*|X-VarHandle.*|IndirectVarHandle|LazyInitializingVarHandle|"
     r"NativeMethodHandle|ConstantBootstraps|SerializedLambda)(\$|$)", "the JVM's own machinery behind invokedynamic and handles; the compiler does this work"),
    (r"(java/lang/foreign|jdk/internal/foreign)/", "a preview feature in Java 21"),
    (r"jdk/internal/vm/vector/", "an incubator feature in Java 21"),
    (r"jdk/internal/(jimage|jrtfs)/", "reads the JDK's runtime image, which a native program does not have"),
    (r"(sun/launcher|jdk/internal/misc/CDS|jdk/internal/agent|jdk/internal/vm/VMSupport)", "starts or serves a JVM"),
    (r"jdk/internal/reflect/(MethodAccessorGenerator|ClassFileAssembler|ByteVector|Label|UTF8|MagicAccessorImpl|"
     r"SerializationConstructorAccessorGenerator|AccessorGenerator)", "writes class files, and there is no JVM to load them"),
]
NOT_LOADED = "class not in the catalog"
NON_API = "the runtime replaces the class and its internals"
BY_DESIGN = [(re.compile(p), reason) for p, reason in BY_DESIGN]
STATUSES = ["VERIFIED", "IMPLEMENTED_UNVERIFIED", "MISSING", "BLOCKED", "WITHHELD", "UNSUPPORTED_BY_DESIGN"]


def declared(path):
    """The names and descriptors of the methods in a class file."""
    data = path.read_bytes()
    count, at, texts, i = struct.unpack_from(">H", data, 8)[0], 10, {}, 1
    sizes = {3: 4, 4: 4, 5: 8, 6: 8, 7: 2, 8: 2, 9: 4, 10: 4, 11: 4, 12: 4, 15: 3, 16: 2, 17: 4, 18: 4, 19: 2, 20: 2}
    while i < count:
        tag = data[at]
        if tag == 1:
            size = struct.unpack_from(">H", data, at + 1)[0]
            texts[i] = data[at + 3:at + 3 + size].decode("utf-8", "replace")
            at += 3 + size
        else:
            at += 1 + sizes[tag]
        i += 2 if tag in (5, 6) else 1
    at += 6
    at += 2 + 2 * struct.unpack_from(">H", data, at)[0]
    found = set()
    for kind in ("field", "method"):
        members = struct.unpack_from(">H", data, at)[0]
        at += 2
        for _ in range(members):
            _, name, descriptor, attributes = struct.unpack_from(">4H", data, at)
            at += 8
            for _ in range(attributes):
                at += 6 + struct.unpack_from(">I", data, at + 2)[0]
            if kind == "method":
                found.add(texts[name] + texts[descriptor])
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("probe", type=pathlib.Path)
    parser.add_argument("coverage", type=pathlib.Path, nargs="*")
    parser.add_argument("--out", type=pathlib.Path)
    parser.add_argument("--methods", help="print the methods with this status and stop")
    args = parser.parse_args()
    report = json.loads(args.probe.read_text())
    ran = collections.defaultdict(set)
    for file in args.coverage:
        for line in file.read_text().splitlines():
            parts = line.split(" ")
            if len(parts) == 4:
                ran[parts[1]].add(parts[2] + parts[3])
    own = pathlib.Path(__file__).resolve().parent.parent / "runtime/classes"
    substitutes = {str(p.relative_to(own))[:-6]: p for p in own.rglob("*.class")}
    # The static methods of `<Class>Methods` add methods to a class the
    # runtime owns (an instance method takes the receiver first) or replace
    # ones that a compiled class cannot run here.
    report_names = {row["name"] for row in report["classes"]}
    added = collections.defaultdict(set)
    for name, path in substitutes.items():
        simple = name.rsplit("/", 1)[-1]
        if not simple.endswith("Methods") or "$" in simple:
            continue
        owner = name[:-len("Methods")]
        if owner not in report_names:
            continue
        receiver = "L" + owner + ";"
        for member in declared(path):
            paren = member.find("(")
            if paren <= 0:
                continue
            method, descriptor = member[:paren], member[paren:]
            if method in ("<init>", "<clinit>"):
                continue
            added[owner].add(member)
            if descriptor.startswith("(" + receiver):
                added[owner].add(method + "(" + descriptor[1 + len(receiver):])
    diagnostics = {(b["class_name"], b["name"] + b["descriptor"]): b["blocker"] for b in report["blocked_methods"]}

    totals, how, classes, reasons, held, withheld_reasons = (collections.Counter() for _ in range(6))
    abstract, packages, examples, rows, listed = 0, collections.defaultdict(collections.Counter), {}, [], []
    for row in report["classes"]:
        name, admission = row["name"], row["admission"]
        design = next((reason for pattern, reason in BY_DESIGN if pattern.match(name)), None)
        non_api = set(row.get("non_api", []))
        source, provided = "compiled", None
        if name in substitutes:
            source, provided = "substituted", declared(substitutes[name])
        elif admission == "runtime":
            source = "runtime"
        counts, blockers = collections.Counter(), collections.Counter()
        kinds = [("compiled", row["compiled"]), ("blocked", row["blocked"]), ("hook", row["runtime_hook"]),
                 ("hook", row["native_bound"]), ("unbound", row["native_unbound"])]
        stops = set(row["stops"])
        for kind, members in kinds:
            for member in members:
                why = None
                if member in ran[name]:
                    status = "VERIFIED"
                elif design:
                    status, why = "UNSUPPORTED_BY_DESIGN", design
                elif admission == "withheld":
                    status = "WITHHELD"
                    why = row.get("withheld_reason") or "withheld by the runtime's catalog"
                elif (admission == "runtime" or provided is not None) and member in non_api:
                    status, why = "UNSUPPORTED_BY_DESIGN", NON_API
                elif kind == "hook":
                    status = "MISSING" if member in stops else "IMPLEMENTED_UNVERIFIED"
                    why = "stops the program when called" if member in stops else None
                elif provided is not None:
                    status = "IMPLEMENTED_UNVERIFIED" if member in provided else "MISSING"
                    why = None if member in provided else "not in our version of the class"
                elif member in added.get(name, ()):
                    status = "IMPLEMENTED_UNVERIFIED"
                elif kind == "unbound":
                    status, why = "MISSING", "native method without an implementation"
                elif kind == "blocked":
                    status, why = "MISSING", diagnostics[name, member]
                elif admission == "not_admitted":
                    status, why = "BLOCKED", NOT_LOADED
                elif admission == "runtime":
                    status, why = "MISSING", "the runtime owns the class and lacks the method"
                else:
                    status = "IMPLEMENTED_UNVERIFIED"
                counts[status] += 1
                if status == "UNSUPPORTED_BY_DESIGN":
                    reasons[why or design] += 1
                elif status == "WITHHELD":
                    withheld_reasons[why] += 1
                elif why:
                    blockers[why] += 1
                    held[why] += 1
                    examples.setdefault(why, f"{name}.{member}")
                if status in ("VERIFIED", "IMPLEMENTED_UNVERIFIED"):
                    how["runtime" if kind == "hook" else source] += 1
                    if status == "VERIFIED":
                        how["verified " + ("runtime" if kind == "hook" else source)] += 1
                if status == args.methods:
                    listed.append(f"{name}.{member}\t{why or ''}")
        abstract += len(row["abstract"])
        totals.update(counts)
        overall = "ABSTRACT" if not counts else next(iter(counts)) if len(counts) == 1 else "PARTIAL"
        classes[overall] += 1
        packages[name.rpartition("/")[0]].update(counts)
        rows.append((name, overall, source if counts and overall not in ("BLOCKED", "WITHHELD") else "", *(counts[s] for s in STATUSES), len(row["abstract"]),
                     "; ".join(f"{why} ({n})" for why, n in blockers.most_common(3) if why != NOT_LOADED)))

    if args.methods:
        print("\n".join(listed))
        return
    print(f"methods with code or native: {sum(totals.values())}, abstract: {abstract}")
    for status in STATUSES:
        print(f"{status:24}{totals[status]:7}")
    print("classes:", ", ".join(f"{k} {v}" for k, v in classes.most_common()))
    print("built from:", ", ".join(f"{k} {how[k]} ({how['verified ' + k]} verified)" for k in ("compiled", "runtime", "substituted")))
    for reason, n in reasons.most_common():
        print(f"  by design {n:6} {reason}")
    for reason, n in withheld_reasons.most_common():
        print(f"  withheld {n:7} {reason}")
    for why, n in held.most_common(15):
        print(f"  holds back {n:6} {why}")
    if not args.out:
        return
    with (args.out / "java-base-inventory.tsv").open("w") as out:
        print("class", "status", "built_from", *(s.lower() for s in STATUSES), "abstract", "blockers", sep="\t", file=out)
        for row in sorted(rows):
            print(*row, sep="\t", file=out)
    with (args.out / "java-base-blockers.tsv").open("w") as out:
        print("methods_held_back", "blocker", "example", sep="\t", file=out)
        for why, n in sorted(held.items(), key=lambda x: (-x[1], x[0])):
            print(n, why, examples[why], sep="\t", file=out)
    with (args.out / "java-base-packages.tsv").open("w") as out:
        print("package", *(s.lower() for s in STATUSES), sep="\t", file=out)
        for name, counts in sorted(packages.items()):
            print(name, *(counts[s] for s in STATUSES), sep="\t", file=out)


main()
