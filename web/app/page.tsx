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
const benchmarks = [
  {
    title: "Hello startup",
    description: "Median process lifetime across 20 runs, in milliseconds.",
    context: "Apple M5 Max · JDK 21 · startup-dominated microbenchmark",
    source: "/blob/main/docs/audit/beta/05_PERFORMANCE_BASELINE.md#runtime-startup--wall-process-lifetime",
    rows: [["Native", 1.99, "1.99 ms"], ["JVM", 21.92, "21.92 ms"]],
  },
  {
    title: "Spring Boot cold build",
    description: "Project B build time with and without a prebuilt dependency pack, in seconds.",
    context: "Apple M1 Pro · JDK 21 · fresh build cache · single runs; pack creation takes 85.42 s separately",
    source: "/blob/main/docs/compiler-performance.md#phase-5-backend-throughput-macos-arm64-2026-12-29",
    rows: [["With pack", 5.32, "5.32 s"], ["Without pack", 63.06, "63.06 s"]],
  },
  {
    title: "Backend cold build",
    description: "Spring Boot cold build before and after the backend optimization phase, in seconds.",
    context: "Apple M5 Max · JDK 21 · --dev · medians of 5",
    source: "/blob/main/docs/development-evidence/backend-phase/README.md#the-whole-phase",
    rows: [["Before", 22.63, "22.63 s"], ["After", 21.03, "21.03 s"]],
  },
  {
    title: "Backend body edit",
    description: "Spring Boot method-body edit before and after the backend optimization phase, in seconds.",
    context: "Apple M5 Max · JDK 21 · --dev · medians of 5",
    source: "/blob/main/docs/development-evidence/backend-phase/README.md#the-whole-phase",
    rows: [["Before", 4.97, "4.97 s"], ["After", 4.61, "4.61 s"]],
  },
  {
    title: "Backend edit memory",
    description: "Peak compiler and linker memory during a Spring Boot body edit, in MB.",
    context: "Apple M5 Max · JDK 21 · --dev · medians of 3",
    source: "/blob/main/docs/development-evidence/backend-phase/README.md#the-whole-phase",
    rows: [["Before", 2701, "2,701 MB"], ["After", 1720, "1,720 MB"]],
  },
  {
    title: "Hello peak memory",
    description: "Peak resident memory during the Hello workload, in MiB.",
    context: "Apple M5 Max · JDK 21 · measured with time -l",
    source: "/blob/main/docs/audit/beta/05_PERFORMANCE_BASELINE.md#size-and-rss",
    rows: [["Native", 1769472, "1.69 MiB"], ["JVM", 41435136, "39.52 MiB"]],
  },
  {
    title: "Features peak memory",
    description: "Peak resident memory during the features workload, in MiB.",
    context: "Apple M5 Max · JDK 21 · measured with time -l",
    source: "/blob/main/docs/audit/beta/05_PERFORMANCE_BASELINE.md#size-and-rss",
    rows: [["Native", 2162688, "2.06 MiB"], ["JVM", 55181312, "52.62 MiB"]],
  },
  {
    title: "AllocDrop peak memory",
    description: "Approximate peak memory for an allocation-heavy workload, in MB.",
    context: "Apple M5 Max · allocation volume grows and nothing is freed",
    source: "/blob/main/docs/audit/beta/05_PERFORMANCE_BASELINE.md#size-and-rss",
    rows: [["Native", 554, "~554 MB"], ["JVM", 110, "~110 MB"]],
  },
  {
    title: "Parallel build scaling",
    description: "Wall time to build 10,000 classes at different worker counts, in seconds.",
    context: "Apple M5 Max · no cache · default profile",
    source: "/blob/main/docs/audit/spacebound/05_PARALLELISM_AUDIT.md#1-scaling",
    rows: [["1 job", 86.70, "86.70 s"], ["2 jobs", 49.84, "49.84 s"], ["4 jobs", 30.46, "30.46 s"], ["8 jobs", 19.99, "19.99 s"], ["12 jobs", 17.81, "17.81 s"], ["18 jobs", 16.42, "16.42 s"]],
  },
  {
    title: "LangCore incremental build",
    description: "Cold build and a method-body edit with recorded-fact invalidation, in seconds.",
    context: "18 cores · JDK 21 · -O0 · medians of 5",
    source: "/blob/main/docs/compiler-performance.md#invalidation-by-recorded-facts-2026-12-31",
    rows: [["Cold", 3.370, "3.370 s"], ["Body edit", 0.358, "0.358 s"]],
  },
  {
    title: "Spring Boot incremental build",
    description: "Cold build and a method-body edit after the backend optimization phase, in seconds.",
    context: "Apple M5 Max · JDK 21 · --dev · medians of 5",
    source: "/blob/main/docs/development-evidence/backend-phase/README.md#the-whole-phase",
    rows: [["Cold", 21.03, "21.03 s"], ["Body edit", 4.61, "4.61 s"]],
  },
  {
    title: "Shared build cache",
    description: "Spring Boot project B cold build alone and after project A in the same cache, in seconds.",
    context: "18 cores · JDK 21 · --dev · medians of 3",
    source: "/blob/main/docs/compiler-performance.md#reuse-between-projects-with-shared-keys-2026-12-31",
    rows: [["Alone", 22.6, "22.6 s"], ["After A", 8.8, "8.8 s"]],
  },
  {
    title: "PetClinic binary size",
    description: "Executable size at two optimization levels, in MiB.",
    context: "macOS arm64 · JDK 21 · final post-merge build",
    source: "/blob/main/docs/binary-size.md",
    rows: [["-O0", 654.46, "654.46 MiB"], ["-O2", 360.88, "360.88 MiB"]],
  },
  {
    title: "Cold and warm cache",
    description: "Phase 4 Ops build wall time with a cold and warm cache, in seconds.",
    context: "Apple M5 Max · --no-default-jdk · one job",
    source: "/blob/main/docs/audit/beta/05_PERFORMANCE_BASELINE.md#spacebound-build-release-binary",
    rows: [["Cold", 0.70, "0.70 s"], ["Warm", 0.36, "0.36 s"]],
  },
  {
    title: "Cross-class static calls",
    description: "Time per call in a dependent-chain microbenchmark, in nanoseconds.",
    context: "Native -O2 vs HotSpot · host under load; source recommends remeasurement",
    source: "/blob/main/docs/audit/spacebound/evidence/runtime-gc/NOTES.md#34-calls-rawcallstxt-50000000-calls-per-case-dependent-chain-load-334",
    rows: [["Native", 1.191, "1.191 ns"], ["HotSpot", 0.3045, "0.3045 ns"]],
  },
] as const;

function Performance() {
  return (
    <section id="performance" className="wrap section performance">
      <h2 className="label">Performance</h2>
      <div className="performance-heading">
        <h3>Measured, with context.</h3>
        <p>Selected results from the repository’s benchmarks. Lower values are better; results depend on the workload and machine.</p>
      </div>
      <div className="benchmark-grid">
        {benchmarks.map((benchmark) => {
          const maximum = Math.max(...benchmark.rows.map(([, value]) => value));
          return (
            <article className="benchmark" key={benchmark.title}>
              <h4>{benchmark.title}</h4>
              <p>{benchmark.description}</p>
              <div className="benchmark-chart" aria-label={`${benchmark.title}: ${benchmark.rows.map(([label, , value]) => `${label} ${value}`).join(", ")}`} role="img">
                {benchmark.rows.map(([label, value, display]) => (
                  <div className="benchmark-row" key={label}>
                    <div className="benchmark-row-label"><span>{label}</span><strong>{display}</strong></div>
                    <div className="benchmark-track"><div className="benchmark-bar" style={{ width: `${value / maximum * 100}%` }} /></div>
                  </div>
                ))}
              </div>
              <p className="benchmark-context">{benchmark.context}</p>
              <a href={repo + benchmark.source}>View benchmark <ArrowUpRight size={15} /></a>
            </article>
          );
        })}
      </div>
      <p className="benchmark-note">These are measurements on individual machines, not general performance guarantees. The startup results do not measure application throughput.</p>
    </section>
  );
}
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
            <div className="label">Ahead-of-time compiler · Beta</div>
            <h1>
              JVM bytecode.
              <br />
              <span>Native binaries.</span>
            </h1>
            <p>
              Spacebound compiles your JARs into standalone native executables.
              Built in Swift with LLVM and Clang. No JVM required at runtime.
              The compiler is currently in beta.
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
        <Performance />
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
