# Image of scripts/linux-check.sh: the toolchain of .github/workflows/linux.yml (swift:6.2-noble, python3, zip) plus
# GNU time for peak_rss, Maven for the Spring gates, and pinned JDKs: Corretto 21, which the gates use, at
# $JAVA_HOME, and Temurin 25 at $JAVA25_HOME. arm64 only, as the pins are.
FROM swift:6.2-noble
COPY install-llvm.sh /tmp/
RUN /tmp/install-llvm.sh \
 && apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      curl ca-certificates maven python3 zip unzip time \
 && rm -rf /var/lib/apt/lists/*
RUN set -e; mkdir -p /opt/jdk21 /opt/jdk25; \
    curl -fsSL -o /tmp/jdk21.tar.gz https://corretto.aws/downloads/resources/21.0.13.1.2/amazon-corretto-21.0.13.1.2-linux-aarch64.tar.gz; \
    echo "55751c47c7e3be3b33af43ccdcf3a6f4814d308390b7400477594d421bd16a53  /tmp/jdk21.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/jdk21.tar.gz -C /opt/jdk21 --strip-components=1; \
    curl -fsSL -o /tmp/jdk25.tar.gz https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jdk_aarch64_linux_hotspot_25.0.5.1_2.tar.gz; \
    echo "c37879e0d08eeb1baa69fcbb7758cd455b7b1c0ceab1e2a136ccb1713c530984  /tmp/jdk25.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/jdk25.tar.gz -C /opt/jdk25 --strip-components=1; \
    rm /tmp/jdk21.tar.gz /tmp/jdk25.tar.gz
ENV LANG=C.UTF-8 JAVA_HOME=/opt/jdk21 JAVA25_HOME=/opt/jdk25
ENV PATH=/opt/jdk21/bin:$PATH
