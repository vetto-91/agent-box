FROM ubuntu:26.04

ARG PUID=1000
ARG PGID=1000
ARG INSTALL_AIDER_AT_BUILD=0
ARG INSTALL_HERMES_AT_BUILD=0

LABEL agentbox.uid="${PUID}" \
      agentbox.gid="${PGID}" \
      agentbox.base="ubuntu26.04" \
      agentbox.version="3"

ENV DEBIAN_FRONTEND=noninteractive

# Compatibilità build Ubuntu 26.04 su host Docker più datati (es. Ubuntu 24.04 docker.io / overlay2 / libseccomp):
# evita che il drop di privilegi verso _apt durante docker build fallisca la lettura dei keyring Signed-By (NO_PUBKEY),
# mantenendo intatta al 100% la verifica crittografica OpenPGP (gpgv) di ogni repository.
RUN printf 'APT::Sandbox::User "root";\n' > /etc/apt/apt.conf.d/99docker-sandbox && \
    chmod 0644 /etc/apt/apt.conf.d/99docker-sandbox && \
    chmod 1777 /tmp

# 1. Aggiornamento security patch OS + strumenti base di sistema per agenti di coding
RUN apt-get update && apt-get upgrade -y --no-install-recommends && apt-get install -y --no-install-recommends \
    git \
    curl \
    wget \
    ca-certificates \
    gnupg \
    openssh-client \
    python3 \
    python3-pip \
    python3-venv \
    pipx \
    ripgrep \
    fd-find \
    jq \
    tmux \
    less \
    nano \
    vim-tiny \
    procps \
    iputils-ping \
    bind9-dnsutils \
    build-essential \
    nodejs \
    npm \
    xauth \
    xclip \
    libx11-6 \
    libx11-xcb1 \
    libxext6 \
    libxrender1 \
    libxtst6 \
    libxi6 \
    libxcb1 \
    libxkbcommon0 \
    libxkbcommon-x11-0 \
    libwayland-client0 \
    libwayland-egl1 \
    libwayland-cursor0 \
    libgl1 \
    libgl1-mesa-dri \
    libegl1 \
    libgles2 \
    libgbm1 \
    libdrm2 \
    libva2 \
    libva-drm2 \
    libvulkan1 \
    mesa-vulkan-drivers \
    libnss3 \
    libasound2t64 \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

# 2. Installa uv (package/tool manager Python velocissimo per Aider e ambienti virtuali)
RUN curl --proto '=https' --tlsv1.2 -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="/usr/local/bin" sh

# 3. Aggiorna npm (da 9.x Ubuntu a npm 11 compatibile con Node 22 in /usr/local/bin/npm) e pre-installa le CLI distribuite via npm
#    (OpenAI Codex/ChatGPT, xAI Grok, Gemini CLI; Claude Code, OpenCode, Pi e Hermes usano gli installer ufficiali curl in $HOME)
RUN npm install -g npm@11 && \
    /usr/local/bin/npm install -g \
    @openai/codex \
    @xai-official/grok \
    @google/gemini-cli \
    && /usr/local/bin/npm cache clean --force

# 3b. Installa Antigravity CLI (agy) se raggiungibile al build, altrimenti wrapper lazy al primo avvio
RUN (curl --proto '=https' --tlsv1.2 -fsSL https://antigravity.google/cli/install.sh | env HOME=/opt/agy-install bash && \
     if [ -x /opt/agy-install/.local/bin/agy ]; then \
         mv /opt/agy-install/.local/bin/agy /usr/local/bin/agy; \
     fi && \
     rm -rf /opt/agy-install) || true
RUN if [ ! -x /usr/local/bin/agy ]; then \
        printf '#!/bin/sh\nset -e\nif [ ! -x "$HOME/.local/bin/agy" ]; then\n  echo "[agent-box] Prima esecuzione di Antigravity CLI (agy): installazione in $HOME/.local..."\n  curl --proto '\''=https'\'' --tlsv1.2 -fsSL https://antigravity.google/cli/install.sh | bash\nfi\nexec "$HOME/.local/bin/agy" "$@"\n' > /usr/local/bin/agy && \
        chmod +x /usr/local/bin/agy; \
    fi

# 4. Wrapper intelligente per Aider (lo pre-installa al build se richiesto,
#    oppure al primo avvio nel volume persistente /home/agent/.local usando uv)
RUN if [ "${INSTALL_AIDER_AT_BUILD}" = "1" ]; then \
        PIPX_HOME=/opt/pipx PIPX_BIN_DIR=/usr/local/bin pipx install aider-chat; \
    else \
        printf '#!/bin/sh\nset -e\nif [ ! -x "$HOME/.local/bin/aider" ]; then\n  echo "[agent-box] Prima esecuzione di Aider: installazione in $HOME/.local tramite uv..."\n  uv tool install --python python3 aider-chat\nfi\nexec "$HOME/.local/bin/aider" "$@"\n' > /usr/local/bin/aider && \
        chmod +x /usr/local/bin/aider; \
    fi

# 4b. Wrapper per Claude Code, Hermes Agent, OpenCode, Pi Agent e Mistral Vibe (installati tramite script curl ufficiali in $HOME)
COPY agent-tools-wrapper.sh /usr/local/bin/agent-tools-wrapper
RUN chmod +x /usr/local/bin/agent-tools-wrapper && \
    ln -sf /usr/local/bin/agent-tools-wrapper /usr/local/bin/claude && \
    ln -sf /usr/local/bin/agent-tools-wrapper /usr/local/bin/opencode && \
    ln -sf /usr/local/bin/agent-tools-wrapper /usr/local/bin/pi && \
    ln -sf /usr/local/bin/agent-tools-wrapper /usr/local/bin/hermes && \
    ln -sf /usr/local/bin/agent-tools-wrapper /usr/local/bin/vibe

# 4c. Versioni GUI / Desktop degli agenti AI (Claude Desktop, ChatGPT/Codex App,
#     OpenCode Desktop, Mistral Vibe Desktop, Firefox, Google Chrome App-Mode, Alacritty)
#     Nota: copia i singoli file in /tmp (mai COPY directory sopra /usr/share/keyrings, che nel legacy builder
#     di Ubuntu 24.04 altera i permessi della directory) e converte tutte le chiavi in formato binario OpenPGP (.gpg).
COPY keyrings/claude-desktop-archive-keyring.asc keyrings/chatgpt-archive-keyring.gpg /tmp/agent-keyrings/
RUN set -eux; \
    chmod 1777 /tmp; \
    install -d -m 0755 /usr/share/keyrings /etc/apt/keyrings; \
    gpg --batch --yes --dearmor -o /usr/share/keyrings/claude-desktop-archive-keyring.gpg /tmp/agent-keyrings/claude-desktop-archive-keyring.asc; \
    cp -f /tmp/agent-keyrings/chatgpt-archive-keyring.gpg /usr/share/keyrings/chatgpt-archive-keyring.gpg; \
    curl --proto '=https' --tlsv1.2 -fsSL https://packages.mozilla.org/apt/repo-signing-key.gpg | \
        gpg --batch --yes --dearmor -o /usr/share/keyrings/packages.mozilla.org.gpg; \
    rm -rf /tmp/agent-keyrings; \
    chmod 0644 \
        /usr/share/keyrings/claude-desktop-archive-keyring.gpg \
        /usr/share/keyrings/chatgpt-archive-keyring.gpg \
        /usr/share/keyrings/packages.mozilla.org.gpg; \
    gpg --show-keys /usr/share/keyrings/claude-desktop-archive-keyring.gpg >/dev/null; \
    gpg --show-keys /usr/share/keyrings/chatgpt-archive-keyring.gpg >/dev/null; \
    gpg --show-keys /usr/share/keyrings/packages.mozilla.org.gpg >/dev/null; \
    echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.gpg] https://downloads.claude.ai/claude-desktop/apt/stable stable main" > /etc/apt/sources.list.d/claude-desktop.list; \
    echo "deb [arch=amd64 signed-by=/usr/share/keyrings/chatgpt-archive-keyring.gpg] https://persistent.oaistatic.com/codex-app-prod/linux/deb stable main" > /etc/apt/sources.list.d/chatgpt.list; \
    echo "deb [signed-by=/usr/share/keyrings/packages.mozilla.org.gpg] https://packages.mozilla.org/apt mozilla main" > /etc/apt/sources.list.d/mozilla.list; \
    chmod 0644 /etc/apt/sources.list.d/claude-desktop.list /etc/apt/sources.list.d/chatgpt.list /etc/apt/sources.list.d/mozilla.list; \
    printf 'Package: *\nPin: origin packages.mozilla.org\nPin-Priority: 1000\n' > /etc/apt/preferences.d/mozilla; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        firefox \
        hicolor-icon-theme \
        claude-desktop \
        chatgpt \
        alacritty \
        dbus-x11 \
        xdg-utils \
        libgtk-3-0t64 \
        libnotify4 \
        libxss1 \
        libatspi2.0-0t64 \
        libsecret-1-0 \
        libcups2t64 \
        libxcb-dri3-0 \
        libxcomposite1 \
        libxdamage1 \
        libxfixes3 \
        libxrandr2 \
        fonts-dejavu-core \
        fonts-liberation; \
    if [ -f /etc/apt/sources.list.d/chatgpt.sources ]; then \
        rm -f /etc/apt/sources.list.d/chatgpt.list; \
    fi; \
    ARCH="$(dpkg --print-architecture)"; \
    if [ "${ARCH}" = "amd64" ] || [ "${ARCH}" = "arm64" ]; then \
        OPENCODE_DEB_URL="$(curl --proto '=https' --tlsv1.2 -fsSL https://api.github.com/repos/anomalyco/opencode/releases?per_page=10 | jq -r --arg arch "${ARCH}" '[.[] | select(.prerelease == false and (.tag_name | startswith("v2.")))][0].assets[] | select(.name == "opencode-desktop-linux-" + $arch + ".deb") | .browser_download_url' 2>/dev/null | head -n 1)"; \
        [ -n "${OPENCODE_DEB_URL}" ] || OPENCODE_DEB_URL="https://github.com/anomalyco/opencode/releases/latest/download/opencode-desktop-linux-${ARCH}.deb"; \
        curl --proto '=https' --tlsv1.2 -fsSL -o /tmp/opencode-desktop.deb "${OPENCODE_DEB_URL}" && \
        apt-get install -y --no-install-recommends /tmp/opencode-desktop.deb && \
        rm -f /tmp/opencode-desktop.deb; \
    fi; \
    if [ "${ARCH}" = "amd64" ]; then \
        VIBE_DEB="$(curl --proto '=https' --tlsv1.2 -fsSL https://storage.googleapis.com/mistralai-ci-desktop-app/latest-linux.yml | awk '/url:.*-amd64-linux\.deb/{print $NF; exit}' 2>/dev/null || true)"; \
        if [ -n "${VIBE_DEB}" ]; then \
            curl --proto '=https' --tlsv1.2 -fsSL -o /tmp/vibe-desktop.deb "https://storage.googleapis.com/mistralai-ci-desktop-app/${VIBE_DEB}" && \
            apt-get install -y --no-install-recommends /tmp/vibe-desktop.deb && \
            rm -f /tmp/vibe-desktop.deb; \
        fi; \
        curl --proto '=https' --tlsv1.2 -fsSL -o /tmp/google-chrome.deb "https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb" && \
        apt-get install -y --no-install-recommends /tmp/google-chrome.deb && \
        rm -f /tmp/google-chrome.deb; \
    fi; \
    chmod 1777 /tmp; \
    chmod 0755 /usr/share/keyrings /etc/apt/sources.list.d; \
    chmod 0644 /usr/share/keyrings/* /etc/apt/sources.list.d/*; \
    rm -rf /var/lib/apt/lists/*

# 4d. Policy anti-telemetria e sandbox container Firefox + voce .desktop
RUN mkdir -p /etc/firefox/policies && \
    printf '{\n  "policies": {\n    "DisableTelemetry": true,\n    "DisableFirefoxStudies": true,\n    "DisablePocket": true,\n    "DisableAppUpdate": true,\n    "DontCheckDefaultBrowser": true,\n    "SkipTermsOfUse": true,\n    "OverrideFirstRunPage": "",\n    "OverridePostUpdatePage": "",\n    "Preferences": {\n      "security.sandbox.warn_unprivileged_namespaces": {\n        "Value": false,\n        "Status": "locked"\n      },\n      "datareporting.healthreport.uploadEnabled": {\n        "Value": false,\n        "Status": "locked"\n      },\n      "datareporting.policy.dataSubmissionEnabled": {\n        "Value": false,\n        "Status": "locked"\n      }\n    },\n    "UserMessaging": {\n      "WhatsNew": false,\n      "ExtensionRecommendations": false,\n      "FeatureRecommendations": false,\n      "SkipOnboarding": true\n    }\n  }\n}\n' > /etc/firefox/policies/policies.json && \
    printf '[Desktop Entry]\nType=Application\nName=Firefox\nComment=Browser Firefox isolato (Agent-Box)\nExec=/usr/local/bin/agent-browser %%u\nIcon=firefox\nTerminal=false\nCategories=Network;WebBrowser;\nMimeType=text/html;text/xml;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;\n' > /usr/share/applications/agent-firefox.desktop

# 4e. GNOME Keyring per Claude Desktop e Rust + Cargo dal sito ufficiale (https://sh.rustup.rs) via curl
ENV RUSTUP_HOME=/opt/rust/rustup
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        gnome-keyring \
        libsecret-tools \
        libcap2-bin; \
    setcap -r /usr/bin/gnome-keyring-daemon 2>/dev/null || true; \
    rm -rf /var/lib/apt/lists/*; \
    mkdir -p /opt/rust; \
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | \
        env RUSTUP_HOME=/opt/rust/rustup CARGO_HOME=/opt/rust/cargo \
        sh -s -- -y --default-toolchain stable --profile default --no-modify-path; \
    chmod -R a+rX /opt/rust

# 4e. Supporto Audio (PulseAudio + ALSA plugin) con possibilità di playback isolato senza microfono
RUN set -eux; \
    if [ -f /etc/apt/sources.list.d/chatgpt.sources ]; then \
        rm -f /etc/apt/sources.list.d/chatgpt.list; \
    fi; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        pulseaudio \
        pulseaudio-utils \
        alsa-utils \
        libasound2-plugins \
        openbox \
        tint2 \
        xdotool \
        x11-xserver-utils \
        x11-utils; \
    setcap -r /usr/bin/pulseaudio 2>/dev/null || true; \
    printf 'pcm.!default {\n    type pulse\n    fallback "sysdefault"\n}\nctl.!default {\n    type pulse\n    fallback "sysdefault"\n}\n' > /etc/asound.conf; \
    rm -rf /var/lib/apt/lists/*

LABEL agentbox.gui="9"

# 5. Crea utente non-root "agent" con UID/GID corrispondenti all'utente host
RUN (userdel -r ubuntu 2>/dev/null || true) && \
    (groupdel ubuntu 2>/dev/null || true) && \
    groupadd -g "${PGID}" -o agent && \
    useradd -m -u "${PUID}" -g "${PGID}" -o -s /bin/bash agent && \
    mkdir -p /workspace /home/agent/.npm-global /home/agent/.local/bin /home/agent/.cache && \
    chown -R "${PUID}:${PGID}" /workspace /home/agent

# Variabili d'ambiente per permettere installazioni utente anche con rootfs read-only
ENV HOME=/home/agent \
    USER=agent \
    TMPDIR=/home/agent/.cache/tmp \
    BUN_TMPDIR=/home/agent/.cache/tmp \
    NPM_CONFIG_PREFIX=/home/agent/.npm-global \
    NPM_CONFIG_CACHE=/home/agent/.cache/npm \
    UV_CACHE_DIR=/home/agent/.cache/uv \
    UV_TOOL_DIR=/home/agent/.local/share/uv/tools \
    UV_TOOL_BIN_DIR=/home/agent/.local/bin \
    PIPX_HOME=/home/agent/.local/pipx \
    PIPX_BIN_DIR=/home/agent/.local/bin \
    CARGO_HOME=/home/agent/.cargo \
    RUSTUP_HOME=/opt/rust/rustup \
    PKG_CONFIG_PATH=/home/agent/.local/sysroot/usr/lib/x86_64-linux-gnu/pkgconfig:/home/agent/.local/sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:/home/agent/.local/sysroot/usr/lib/pkgconfig:/home/agent/.local/sysroot/usr/share/pkgconfig \
    PKG_CONFIG_ALLOW_SYSTEM_LIBS=1 \
    PKG_CONFIG_ALLOW_SYSTEM_CFLAGS=1 \
    CPATH=/home/agent/.local/sysroot/usr/include/x86_64-linux-gnu:/home/agent/.local/sysroot/usr/include/aarch64-linux-gnu:/home/agent/.local/sysroot/usr/include \
    LIBRARY_PATH=/home/agent/.local/sysroot/usr/lib/x86_64-linux-gnu:/home/agent/.local/sysroot/lib/x86_64-linux-gnu:/home/agent/.local/sysroot/usr/lib/aarch64-linux-gnu:/home/agent/.local/sysroot/lib/aarch64-linux-gnu:/home/agent/.local/sysroot/usr/lib \
    LD_LIBRARY_PATH=/home/agent/.local/sysroot/usr/lib/x86_64-linux-gnu:/home/agent/.local/sysroot/lib/x86_64-linux-gnu:/home/agent/.local/sysroot/usr/lib/aarch64-linux-gnu:/home/agent/.local/sysroot/lib/aarch64-linux-gnu:/home/agent/.local/sysroot/usr/lib \
    SSL_CERT_FILE=/tmp/ca-certificates.crt \
    REQUESTS_CA_BUNDLE=/tmp/ca-certificates.crt \
    CURL_CA_BUNDLE=/tmp/ca-certificates.crt \
    NODE_EXTRA_CA_CERTS=/tmp/ca-certificates.crt \
    BROWSER=/usr/local/bin/agent-browser \
    PATH="/home/agent/.pi/bin:/home/agent/.hermes/bin:/home/agent/.local/sysroot/usr/bin:/home/agent/.local/sysroot/bin:/home/agent/.cargo/bin:/opt/rust/cargo/bin:/home/agent/.npm-global/bin:/home/agent/.local/bin:/usr/local/sbin:/usr/local/bin:/home/agent/.opencode/bin:/usr/sbin:/usr/bin:/sbin:/bin"

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY agent-gui-launcher.sh /usr/local/bin/agent-gui-launcher
COPY agent-apt.sh /usr/local/bin/agent-apt
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/agent-gui-launcher /usr/local/bin/agent-apt && \
    for cmd in sudo apt apt-get; do \
        ln -sf /usr/local/bin/agent-apt "/usr/local/bin/${cmd}"; \
    done && \
    for cmd in \
        claude-desktop claude-gui \
        chatgpt-desktop chatgpt-gui codex-desktop codex-gui \
        opencode-desktop opencode-gui opencode-web \
        aider-desktop aider-gui \
        grok-desktop grok-gui \
        gemini-desktop gemini-gui \
        agy-desktop agy-gui antigravity-desktop antigravity-gui \
        pi-desktop pi-gui \
        hermes-desktop hermes-gui \
        vibe-desktop vibe-gui mistral-desktop mistral-gui \
        firefox-desktop firefox-gui browser agent-browser \
        agent-webapp-open; do \
        ln -sf /usr/local/bin/agent-gui-launcher "/usr/local/bin/${cmd}"; \
    done && \
    find / -xdev -perm /6000 -type f -exec chmod a-s {} + 2>/dev/null || true

USER ${PUID}:${PGID}
WORKDIR /workspace

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["/bin/bash"]
