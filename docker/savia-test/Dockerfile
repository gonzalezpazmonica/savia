FROM ubuntu:22.04@sha256:b000e69a50ff940390233025e7a337fb8469b509e2334fa4d018ac30f3e18cdb

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    NODE_VERSION=20

# Base deps
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl ca-certificates git jq bc && \
    rm -rf /var/lib/apt/lists/*

# Node.js (for Claude Code CLI)
RUN curl -fsSL https://deb.nodesource.com/setup_${NODE_VERSION}.x | bash - && \
    apt-get install -y nodejs && \
    rm -rf /var/lib/apt/lists/*

# Claude Code CLI
RUN npm install -g @anthropic-ai/claude-code@2.1.332

# Workspace
WORKDIR /workspace
COPY . /test-harness/

# The pm-workspace repo gets mounted at /workspace
# API key via env: ANTHROPIC_API_KEY

ENTRYPOINT ["bash", "/test-harness/harness.sh"]
CMD ["--mock"]
