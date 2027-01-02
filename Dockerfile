# OpenCode Sandbox — OpenCode (V2) + personal agents workflow (~/.agents)
# ponytail: minimal viable image; add build tools (gcc, make) when native modules needed

ARG NODE_VERSION=22
FROM node:${NODE_VERSION}-bookworm-slim

# Build args for pinning
# V2 CLI is published as @opencode/cli (the V1 npm name `opencode-ai` stops at 1.x).
# Pin it to the same major/minor your local client runs so server APIs match.
ARG OPENCODE_VERSION=2.6.7
ARG AGENTS_REF=2df80f70d4df151b23916dd131bbf80e3cd35fc1

# Rename existing node user/group to opencode (UID/GID 1000 preserved)
RUN groupmod -n opencode node && usermod -l opencode -d /home/opencode -m node

# System packages (dev tooling, CLIs)
RUN apt-get update && apt-get install -y --no-install-recommends \
    unzip \
    git \
    tmux \
    curl \
    ripgrep \
    jq \
    procps \
    python3 \
    python3-pip \
    ca-certificates \
    openssh-client \
    gnupg \
    xdg-utils \
    && rm -rf /var/lib/apt/lists/*

# GitHub CLI (gh)
RUN curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | gpg --dearmor -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update && apt-get install -y gh \
    && rm -rf /var/lib/apt/lists/*

# GitLab CLI (glab) — version pinned
ARG GLAB_VERSION=1.117.0
RUN curl -fsSL "https://gitlab.com/gitlab-org/cli/-/releases/v${GLAB_VERSION}/downloads/glab_${GLAB_VERSION}_linux_$(dpkg --print-architecture).deb" -o /tmp/glab.deb \
    && dpkg -i /tmp/glab.deb && rm /tmp/glab.deb

# AWS CLI v2
RUN curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip" -o /tmp/awscliv2.zip \
    && cd /tmp && unzip -q awscliv2.zip && ./aws/install && rm -rf aws awscliv2.zip

# OpenCode CLI (version-pinned, V2 package name)
RUN npm install -g @opencode/cli@${OPENCODE_VERSION}

# Ensure opencode homedir and shell
RUN chsh -s /bin/bash opencode

# Volume mount points (owned by opencode)
RUN mkdir -p /home/opencode/projects \
             /home/opencode/data \
             /home/opencode/state \
             /home/opencode/scratchpad \
             /home/opencode/sessions \
    && chown -R opencode:opencode /home/opencode

# Clone the personal agents workflow repo at a pinned commit into ~/.agents.
# This is the global AGENTS.md authority + skill pack (planner/coder/review/tester/...).
USER opencode
WORKDIR /home/opencode
RUN git clone --single-branch https://github.com/vianhanif/agents /home/opencode/.agents \
    && cd /home/opencode/.agents \
    && git checkout --detach "${AGENTS_REF}" \
    && git rev-parse --verify HEAD > /dev/null \
    && echo "agents pinned at $(git rev-parse --short HEAD)"

# Persist OpenCode state (session DB, history) into the mounted sessions volume
ENV XDG_DATA_HOME="/home/opencode/sessions"

# OpenCode global config (provider + MCP + permissions) baked into the image
RUN mkdir -p /home/opencode/.config/opencode
COPY --chown=opencode:opencode config/opencode.json /home/opencode/.config/opencode/opencode.json

# Copy entrypoint
COPY --chown=opencode:opencode scripts/entrypoint.sh /home/opencode/entrypoint.sh
RUN chmod +x /home/opencode/entrypoint.sh

WORKDIR /home/opencode
ENTRYPOINT ["/home/opencode/entrypoint.sh"]
