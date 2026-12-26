# Shared development environment for Tokotachi + Claude Code
#
# Versions are pinned by ARG. To upgrade, open a merge request that changes the
# ARG, then have everyone run "Dev Containers: Rebuild Container" after merging.
# Never put API keys or tokens in this file or in build arguments.
FROM mcr.microsoft.com/devcontainers/base:3.0.9-ubuntu24.04

ARG TT_VERSION=0.10.1
ARG GO_VERSION=1.27.5
ARG NODE_VERSION=24.24.0
ARG GH_VERSION=2.108.0
ARG CLAUDE_CODE_VERSION=2.1.352

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

# Mostly provided by the base image, but listed explicitly
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git jq xz-utils \
 && rm -rf /var/lib/apt/lists/*

# Go (official archive)
RUN arch="$(dpkg --print-architecture)"; f="go${GO_VERSION}.linux-${arch}.tar.gz"; \
    cd /tmp; curl -fsSLO "https://dl.google.com/go/${f}"; \
    echo "$(curl -fsSL "https://dl.google.com/go/${f}.sha256")  ${f}" | sha256sum -c -; \
    tar -xzf "${f}" -C /usr/local; rm "${f}"

# Node.js (official archive)
RUN case "$(dpkg --print-architecture)" in amd64) arch=x64;; arm64) arch=arm64;; *) exit 1;; esac; \
    f="node-v${NODE_VERSION}-linux-${arch}.tar.xz"; base="https://nodejs.org/dist/v${NODE_VERSION}"; \
    cd /tmp; curl -fsSLO "${base}/${f}"; \
    curl -fsSL "${base}/SHASUMS256.txt" | grep -F "  ${f}" | sha256sum -c -; \
    tar -xJf "${f}" -C /usr/local --strip-components=1 --no-same-owner \
        --exclude='*/CHANGELOG.md' --exclude='*/README.md' --exclude='*/LICENSE'; rm "${f}"

# GitHub CLI (GitHub Releases)
RUN f="gh_${GH_VERSION}_linux_$(dpkg --print-architecture).deb"; \
    base="https://github.com/cli/cli/releases/download/v${GH_VERSION}"; \
    cd /tmp; curl -fsSLO "${base}/${f}"; \
    curl -fsSL "${base}/gh_${GH_VERSION}_checksums.txt" | grep -F "  ${f}" | sha256sum -c -; \
    dpkg -i "${f}"; rm "${f}"

# tt (GitHub Releases)
RUN f="tt_linux_$(dpkg --print-architecture).tar.gz"; \
    base="https://github.com/axsh/tokotachi/releases/download/v${TT_VERSION}"; \
    mkdir /tmp/tt; cd /tmp/tt; curl -fsSLO "${base}/${f}"; \
    curl -fsSL "${base}/checksums.txt" | grep -F "${f}" | sha256sum -c -; \
    tar -xzf "${f}"; install -m 0755 "$(find . -type f -name tt | head -1)" /usr/local/bin/tt; \
    rm -rf /tmp/tt

# Create the mount points first so that new named volumes are owned by vscode
RUN install -d -o vscode -g vscode -m 0700 /home/vscode/.claude /home/vscode/.config /home/vscode/.config/gh

# Let git reuse the gh login over HTTPS, even after the container is rebuilt
RUN git config --system credential.https://github.com.helper '!/usr/bin/gh auth git-credential'

ENV GOPATH=/home/vscode/go
ENV PATH=/home/vscode/.local/bin:/home/vscode/go/bin:/usr/local/go/bin:${PATH}

# Claude Code (officially recommended native installer, run as a non-root user)
USER vscode
RUN curl -fsSL https://claude.ai/install.sh | bash -s -- "${CLAUDE_CODE_VERSION}"
USER root
