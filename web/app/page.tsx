import Galaxy from "./Galaxy";
import {
  ArrowRight,
  ArrowUpRight,
  BookOpen,
  Boxes,
  CodeXml,
  Layers,
  ScanSearch,
  Workflow,
  Zap,
} from "lucide-react";
import { Pipeline, QuickStart, Navigation } from "./controls";

const repo = "https://github.com/alex-cova/spacebound";
const features = [
  [
    Zap,
    "Incremental builds",
    "Reuse cached objects and run Clang jobs in parallel. Unchanged modules skip recompilation.",
    "#build-cache",
  ],
  [
    ScanSearch,
    "Precise diagnostics",
    "Find unsupported bytecode by class, method and instruction offset before you ship.",
    "#features",
  ],
  [
    Layers,
    "Managed memory",
    "A small C runtime handles allocation and collects unreachable objects, including cycles.",
    "/blob/main/docs/garbage-collection.md",
  ],
  [
    Boxes,
    "Reusable libraries",
    "Compile dependencies once into static archives and link them into multiple apps.",
    "#usage",
  ],
  [
    CodeXml,
    "Swift integration",
    "Import Java classes into Swift packages and catch Java exceptions as Swift errors.",
    "/blob/main/docs/swift.md",
  ],
  [
    Workflow,
    "Build profiles",
    "Use --dev while iterating, then switch to --release for optimized native code.",
    "/blob/main/docs/development-compilation.md",
  ],
] as const;

function Brand() {
  return (
    <a className="brand" href="#top">
      <img width="42" height="42" src="/patch.webp" alt="" />
      Spacebound
    </a>
  );
}

export default function Home() {
  return (
    <div id="top">
      <header>
        <div className="wrap bar">
          <Brand />
          <Navigation />
          <a className="github" href={repo}>
            <svg
              width="19"
              height="19"
              fill="currentColor"
              viewBox="0 0 24 24"
              aria-hidden="true"
            >
              <path d="M12 0a12 12 0 0 0-3.8 23.39c.6.11.82-.26.82-.58v-2.23c-3.34.73-4.04-1.42-4.04-1.42-.55-1.38-1.34-1.75-1.34-1.75-1.09-.74.09-.73.09-.73 1.2.09 1.84 1.24 1.84 1.24 1.07 1.83 2.81 1.3 3.5.99.1-.78.41-1.31.76-1.61-2.67-.3-5.47-1.33-5.47-5.93 0-1.31.47-2.38 1.24-3.22-.12-.3-.54-1.52.12-3.18 0 0 1.01-.32 3.3 1.23a11.5 11.5 0 0 1 6 0c2.29-1.55 3.3-1.23 3.3-1.23.66 1.66.24 2.88.12 3.18a4.65 4.65 0 0 1 1.24 3.22c0 4.61-2.81 5.62-5.48 5.92.43.37.81 1.1.81 2.22v3.3c0 .32.22.7.83.58A12 12 0 0 0 12 0" />
            </svg>
            GitHub <ArrowUpRight size={16} />
          </a>
        </div>
      </header>
      <main>
        <section className="hero">
          <Galaxy />
          <img
            className="patch"
            src="/patch.webp"
            width="1254"
            height="1254"
            alt="Spacebound – Java to Native mission patch"
            fetchPriority="high"
          />
          <div className="wrap">
            <div className="label">Ahead-of-time compiler</div>
            <h1>
              JVM bytecode.
              <br />
              <span>Native binaries.</span>
            </h1>
            <p>
              Spacebound compiles your JARs into standalone native executables.
              Built in Swift with LLVM and Clang. No JVM required at runtime.
            </p>
            <div className="actions">
              <a className="primary" href="#quick-start">
                Get started <ArrowRight size={19} />
              </a>
              <a className="secondary" href={repo + "#readme"}>
                <BookOpen size={18} />
                Documentation
              </a>
            </div>
          </div>
        </section>
        <section id="pipeline" className="wrap section">
          <h2 className="label">How it works</h2>
          <Pipeline />
        </section>
        <section id="features" className="wrap section">
          <h2 className="label">Features</h2>
          <div className="features">
            {features.map(([Icon, title, description, path]) => (
              <a key={title} href={repo + path}>
                <Icon size={28} />
                <h3>
                  {title} <ArrowUpRight size={18} />
                </h3>
                <p>{description}</p>
              </a>
            ))}
          </div>
        </section>
        <section id="quick-start" className="wrap section start">
          <div>
            <h2 className="label">Quick start</h2>
            <h3>Build your first binary.</h3>
            <p>
              Start on Apple silicon with macOS 14+, Swift 6, Clang and JDK 21.
              This example uses the built-in Java subset.
            </p>
            <a href={repo + "/blob/main/docs/portability.md"}>
              Linux and platform notes <ArrowUpRight size={16} />
            </a>
          </div>
          <QuickStart />
        </section>
      </main>
      <footer className="wrap bar">
        <Brand />
        <a href={repo + "/blob/main/LICENSE"}>MIT License</a>
        <a href="#top">Back to top ↑</a>
      </footer>
    </div>
  );
}
