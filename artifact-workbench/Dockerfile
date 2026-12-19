# Ghidra runs on the Temurin JDK
FROM eclipse-temurin:25-jdk@sha256:b8705e936964c228dfce359e63dbf08f6c69cb380ed1d576b1f6b1064f15567d AS base

# The pinned Node.js archive targets Linux amd64
ARG TARGETARCH

# Refresh the Ubuntu snapshot together with the base image.
RUN snapshot=20261219T150000Z && \
  test "$TARGETARCH" = amd64 && \
  test "$(id -u ubuntu):$(id -g ubuntu)" = 1000:1000 && \
  apt-get -S "$snapshot" -o APT::Update::Error-Mode=any update && \
  apt-get -S "$snapshot" install -y --no-install-recommends \
  ca-certificates \
  curl \
  procps \
  python3 \
  python3-pefile \
  unzip \
  xz-utils && \
  apt-get clean && rm -rf /var/lib/apt/lists/*

# Fetch Ghidra independently of changes to the Node dependencies.
FROM base AS ghidra
RUN ghidra_version=12.2 && \
  curl -fsSL --retry 3 -o /tmp/ghidra.zip \
  "https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_${ghidra_version}_build/ghidra_${ghidra_version}_PUBLIC_20261016.zip" && \
  echo '2c2cd776db3c1f6a097ba418922378ac3649cadd5e844a6f5f088ae628a7be67  /tmp/ghidra.zip' | sha256sum -c - && \
  unzip -q /tmp/ghidra.zip -d /opt && \
  mv "/opt/ghidra_${ghidra_version}_PUBLIC" /opt/ghidra && \
  rm /tmp/ghidra.zip

FROM base
RUN node_version=24.22.3 && \
  curl -fsSL --retry 3 -o /tmp/node.tar.xz \
  "https://nodejs.org/dist/v${node_version}/node-v${node_version}-linux-x64.tar.xz" && \
  echo '4f2b175a6d53a5c617a80dba2676238a0688cef28c6da4eba35c7d844e66fcfb  /tmp/node.tar.xz' | sha256sum -c - && \
  tar -xJf /tmp/node.tar.xz -C /usr/local --strip-components=1 && \
  rm /tmp/node.tar.xz

# Only OpenCode needs its installation script to select the native binary.
WORKDIR /opt/artifact-workbench
COPY package.json package-lock.json ./
RUN npm ci --engine-strict --ignore-scripts --no-audit --no-fund && \
  npm cache clean --force
RUN --network=none npm --prefix node_modules/opencode-ai --ignore-scripts run postinstall
ENV PATH="/opt/artifact-workbench/node_modules/.bin:${PATH}"
COPY --from=ghidra /opt/ghidra /opt/ghidra

# Copy the workbench configuration into the image
COPY opencode.json case-instructions.md bridge.mjs /opt/artifact-workbench/
COPY --chmod=0755 workbench /usr/local/bin/workbench
ENV GHIDRA_INSTALL_DIR=/opt/ghidra \
  REA_GHIDRA_CHECKPOINT_DIR=/home/ubuntu/ghidra-checkpoints \
  OPENCODE_CONFIG=/opt/artifact-workbench/opencode.json \
  OPENCODE_DISABLE_PROJECT_CONFIG=1 \
  OPENCODE_DISABLE_AUTOUPDATE=1

# Start OpenCode in the case directory as the base image's non-root user
WORKDIR /case
USER ubuntu
ENTRYPOINT ["workbench"]
