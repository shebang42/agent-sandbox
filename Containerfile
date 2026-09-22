# syntax=docker/dockerfile:1
#
# Sandbox image for terminal coding agents (Claude Code and Pi).
# Designed for Apple `container`: each run is its own lightweight VM that only
# sees the project directory you mount into it - never your home directory.
#
# Build / refresh:  agent-sandbox build      (full upgrade: agent-sandbox update)
#
FROM docker.io/library/node:22-bookworm-slim

# Match the host user so files written to mounted volumes stay owned by you on
# the host (no chown dance afterwards). `agent-sandbox build` passes your real
# ids with --build-arg; these defaults (macOS first user, group staff) are only
# used when you build the image by hand.
ARG UID=501
ARG GID=20
ARG USERNAME=agent

# Agent versions. `latest` is resolved when this layer is built, and the build
# cache keeps it until `agent-sandbox update` rebuilds without cache. Set an
# exact version here for a reproducible image.
ARG CLAUDE_CODE_VERSION=latest
ARG PI_VERSION=latest

ENV DEBIAN_FRONTEND=noninteractive

# Base toolchain the agents rely on (fast search, git, native-module builds,
# and a system Python 3 so inherited hooks / ad-hoc scripts have an interpreter).
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      git \
      jq \
      less \
      procps \
      ripgrep \
      openssh-client \
      build-essential \
      python3 \
      python-is-python3 \
 && rm -rf /var/lib/apt/lists/*

# uv: the default Python package/dependency manager, from the official image.
# Pin by replacing `latest`, for example ghcr.io/astral-sh/uv:0.9.2
# (The apt `python3` above is the system interpreter that satisfies tools and
# hooks expecting `python3`/`python` on PATH; uv still manages project envs,
# including pinning the project's own Python version, e.g. 3.13.)
COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/

# The coding agents. Both are plain npm packages, so they share one base image.
RUN npm install -g "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}"
# Pi recommends installing without npm lifecycle scripts.
RUN npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}" \
 && npm cache clean --force

# Keep the installed agent fixed to the image; upgrade by rebuilding, not at runtime.
ENV DISABLE_AUTOUPDATER=1

# Copies inherited config files into place at start (see entrypoint.sh).
COPY entrypoint.sh /usr/local/bin/agent-sandbox-entrypoint

# A non-root user whose UID/GID match the host user.
RUN (groupadd -g "${GID}" "${USERNAME}" || true) \
 && useradd -m -u "${UID}" -g "${GID}" -s /bin/bash "${USERNAME}" \
 && mkdir -p "/home/${USERNAME}/.claude" "/home/${USERNAME}/.pi" "/home/${USERNAME}/.inherit" /work \
 && chown -R "${UID}:${GID}" "/home/${USERNAME}" /work

USER ${USERNAME}
WORKDIR /work
ENTRYPOINT ["/usr/local/bin/agent-sandbox-entrypoint"]
CMD ["/bin/bash"]
