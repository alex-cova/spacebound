#!/usr/bin/env python3
"""Go counterparts of the `hello` and `classes` workloads in genjava.py.

The Go program has the same shape as the Java one: N types with the same
fields and methods (an interface method, a switch, string building, a private
helper loop, and for every 10th type a slice and a map), grouped 100 per
group function, called from main, printing a checksum. It is a reference for
build-time and size scale only. Go has no class loading, reflection metadata
of the same kind, JDK library closure, or Java exception semantics, so the
comparison is not of equivalent programs; see 02_PERFORMANCE_BASELINE.md.

  gengo.py hello <out-dir>
  gengo.py classes <out-dir> --n N
"""
import argparse
import math
import os


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def gen_hello(out, n):
    write(f"{out}/go.mod", "module bench\n\ngo 1.22\n")
    write(f"{out}/main.go", 'package main\n\nimport "fmt"\n\nfunc main() {\n\tfmt.Println("Hello, World!")\n}\n')


def gen_classes(out, n):
    write(f"{out}/go.mod", "module bench\n\ngo 1.22\n")
    write(f"{out}/op/op.go", """package op

type Op interface {
	Apply(x int32) int32
}

func Twice(o Op, x int32) int32 { return o.Apply(o.Apply(x)) }
""")
    for i in range(n):
        pkg = f"p{i // 1000}"
        coll = ""
        if i % 10 == 0:
            coll = f"""
func (c *C{i}) Collect(n int) int32 {{
	list := make([]int32, 0)
	for j := 0; j < n; j++ {{
		list = append(list, int32(j)*c.a)
	}}
	m := map[string]int32{{}}
	m[c.name] = int32(len(list))
	return m[c.name] + list[n-1]
}}
"""
        write(f"{out}/{pkg}/c{i}.go", f"""package {pkg}

import (
	"bench/op"
	"strconv"
)

const K{i} = {i % 97}

type C{i} struct {{
	seed int32
	a    int32
	b    int64
	name string
	next op.Op
}}

func NewC{i}(a int32) *C{i} {{ return &C{i}{{seed: a, a: a, b: int64(a) * 3, name: "C{i}"}} }}

func (c *C{i}) Apply(x int32) int32 {{ return c.helper(x) + K{i} }}

func (c *C{i}) helper(x int32) int32 {{
	var s int32
	for j := int32(0); j < (x&7)+1; j++ {{
		s += (j * 31) ^ c.a
		if s&1 == 0 {{
			s += 3
		}} else {{
			s -= 1
		}}
	}}
	return s
}}

func (c *C{i}) Compute(x int32) int32 {{
	switch x & 3 {{
	case 0:
		return x + c.a
	case 1:
		return x*31 - int32(c.b)
	case 2:
		return x ^ 0x55
	default:
		return -x
	}}
}}

func (c *C{i}) Describe() string {{
	return c.name + ":" + strconv.Itoa(int(c.a)) + "/" + strconv.FormatInt(c.b, 10)
}}

func (c *C{i}) Base(x int32) int32 {{ return x + c.seed }}

func (c *C{i}) Link(o op.Op) {{ c.next = o }}

func (c *C{i}) Chain(x int32) int32 {{
	if c.next == nil {{
		return x
	}}
	return c.next.Apply(x) + 1
}}
{coll}""")
    groups = math.ceil(n / 100)
    for g in range(groups):
        lines, imports, prev = [], set(), None
        for i in range(g * 100, min(n, (g + 1) * 100)):
            pkg = f"p{i // 1000}"
            imports.add(pkg)
            v = f"c{i}"
            lines.append(f"\t{v} := {pkg}.NewC{i}(seed + {i % 13})")
            lines.append(f"\tsum += int64({v}.Apply(seed) + {v}.Compute(seed) + int32(len({v}.Describe())) + {v}.Base(1))")
            if i % 10 == 0:
                lines.append(f"\tsum += int64({v}.Collect(3))")
            if prev:
                lines.append(f"\t{v}.Link({prev})")
                lines.append(f"\tsum += int64({v}.Chain(seed) + op.Twice({v}, 1))")
            prev = v
        imp = "\n".join(f'\t"bench/{p}"' for p in sorted(imports))
        write(f"{out}/g/g{g}.go", f"""package g

import (
	"bench/op"
{imp}
)

var _ = op.Twice

func Run{g}(seed int32) int64 {{
	var sum int64
{chr(10).join(lines)}
	return sum
}}
""")
    calls = "\n".join(f"\tsum += g.Run{g}({g % 7})" for g in range(groups))
    write(f"{out}/main.go", f"""package main

import (
	"bench/g"
	"fmt"
)

func main() {{
	var sum int64
{calls}
	fmt.Println("checksum=" + fmt.Sprint(sum))
}}
""")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("kind", choices=["hello", "classes"])
    p.add_argument("out")
    p.add_argument("--n", type=int, default=100)
    a = p.parse_args()
    {"hello": gen_hello, "classes": gen_classes}[a.kind](a.out, a.n)


if __name__ == "__main__":
    main()
