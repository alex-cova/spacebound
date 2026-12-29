import "./style.css";

export const metadata = {
  title: "Spacebound — JVM to native compiler",
  description:
    "Compile JARs and Java class files into standalone native executables with Spacebound, an open-source ahead-of-time compiler built in Swift.",
  icons: { icon: "/patch.webp" },
};

export default function Layout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
