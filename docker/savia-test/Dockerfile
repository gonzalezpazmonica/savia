# node:22-bookworm-slim por digest: claude-code exige node >= 22 (SE-465 S1/S2).
FROM node:22-bookworm-slim@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8

# Base deps
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl ca-certificates git jq bc && \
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
