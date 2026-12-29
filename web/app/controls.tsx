"use client";

import { useState } from "react";
import {
  ArrowRight,
  Binary,
  Check,
  Copy,
  Cpu,
  FileBox,
  Menu,
  ShieldCheck,
  X,
} from "lucide-react";

export function Navigation() {
  const [open, setOpen] = useState(false);
  return (
    <nav
      onKeyDown={(e) => {
        if (e.key === "Escape") setOpen(false);
      }}
    >
      <button
        aria-label="Toggle navigation"
        aria-expanded={open}
        onClick={() => setOpen(!open)}
      >
        {open ? <X /> : <Menu />}
      </button>
      <div className={open ? "open" : ""} onClick={() => setOpen(false)}>
        <a href="#pipeline">How it works</a>
        <a href="#features">Features</a>
        <a href="#performance">Performance</a>
        <a href="#quick-start">Quick start</a>
      </div>
    </nav>
  );
}

const stages = [
  [
    FileBox,
    "JAR input",
    "Read class files",
    "Start with a JAR or a directory of .class files. Spacebound uses the manifest’s Main-Class unless you supply --main-class.",
  ],
  [
    ShieldCheck,
    "Verification",
    "Check bytecode",
    "Starting from main, Spacebound traces reachable methods and verifies the stack and local variables across control flow.",
  ],
  [
    Binary,
    "LLVM IR",
    "Generate code",
    "The compiler translates verified bytecode into LLVM intermediate representation, including calls to the runtime for operations like object allocation.",
  ],
  [
    Cpu,
    "Native binary",
    "Compile and link",
    "Clang compiles the generated IR and links the C runtime into a standalone executable for your target platform.",
  ],
] as const;

export function Pipeline() {
  const [active, setActive] = useState<number | null>(null);
  return (
    <>
      <div className="steps">
        {stages.map(([Icon, title, subtitle], i) => (
          <button
            key={title}
            aria-expanded={active === i}
            aria-controls="detail"
            onClick={() => setActive(active === i ? null : i)}
          >
            <Icon size={39} strokeWidth={1.45} />
            <span>
              {title}
              <small>{subtitle}</small>
            </span>
            {i < stages.length - 1 && (
              <ArrowRight className="connector" strokeWidth={1.3} />
            )}
          </button>
        ))}
      </div>
      <p id="detail" hidden={active === null}>
        {active !== null && stages[active][3]}
      </p>
    </>
  );
}

const commands = [
  [
    "Install",
    "git clone https://github.com/alex-cova/spacebound.git\ncd spacebound\nswift build -c release",
  ],
  [
    "Create JAR",
    `echo 'public class Hello {
  public static void main(String[] args) {
    System.out.println("Hello, Spacebound!");
  }
}' > Hello.java
javac --release 21 Hello.java
jar cfe hello.jar Hello Hello.class`,
  ],
  [
    "Compile & run",
    ".build/release/spacebound build --no-default-jdk hello.jar -o hello\n./hello",
  ],
];

export function QuickStart() {
  const [index, setIndex] = useState(0);
  const [status, setStatus] = useState("");
  async function copy() {
    try {
      await navigator.clipboard.writeText(commands[index][1]);
      setStatus("Copied");
    } catch {
      setStatus("Select and copy manually");
    }
    setTimeout(() => setStatus(""), 2500);
  }
  return (
    <div className="terminal">
      <div>
        {commands.map(([name], i) => (
          <button
            key={name}
            aria-pressed={index === i}
            onClick={() => {
              setIndex(i);
              setStatus("");
            }}
          >
            {i + 1}. {name}
          </button>
        ))}
      </div>
      <pre>
        <code>{commands[index][1]}</code>
      </pre>
      <button onClick={copy} aria-live="polite">
        {status === "Copied" ? <Check size={16} /> : <Copy size={16} />}
        {status || "Copy commands"}
      </button>
    </div>
  );
}
