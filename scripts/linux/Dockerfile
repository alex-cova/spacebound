# Image of scripts/linux-check.sh: the toolchain of .github/workflows/linux.yml
# (swift:6.2-noble, JDK 21, python3, zip) plus GNU time for peak_rss.
FROM swift:6.2-noble
COPY install-llvm.sh /tmp/
RUN /tmp/install-llvm.sh \
 && apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      openjdk-21-jdk-headless python3 zip time \
 && rm -rf /var/lib/apt/lists/*
ENV LANG=C.UTF-8
