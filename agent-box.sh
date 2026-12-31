#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

RUNTIME_DIR="${SCRIPT_DIR}/.runtime"
RUNTIME_OVERRIDE_FILE="${RUNTIME_DIR}/docker-compose.override.yml"

# Opzioni CLI (valorizzate prima del sottocomando)
CLI_EXTRA_VOLUMES=()
CLI_CPUS=""
CLI_RAM=""
CLI_GPU=""
CLI_DISPLAY_MODE=""
CLI_SCREEN_SIZE=""
CLI_FULLSCREEN=""
CLI_AUDIO=""
CLI_MIC=""
CLI_CLIPBOARD=""
CLI_FW_PROFILE=""

print_usage() {
    cat <<EOF
Utilizzo: $0 [OPZIONI] <COMANDO> [cartella_progetto] [argomenti...]

Comandi CLI:
  check-deps (doctor), pull, build, shell, exec, apt, fw-profile, test-popup, test-isolation, logs, stop
  claude, chatgpt (codex), grok, agy, pi, gemini, opencode, aider, hermes, vibe (mistral)

Comandi GUI / Desktop:
  claude-desktop (claude-gui), chatgpt-desktop (chatgpt-gui / codex-desktop / codex-gui),
  opencode-desktop (opencode-gui / opencode-web), aider-desktop (aider-gui),
  grok-desktop (grok-gui), gemini-desktop (gemini-gui),
  agy-desktop (agy-gui / antigravity-desktop), pi-desktop (pi-gui),
  hermes-desktop (hermes-gui), vibe-desktop (vibe-gui / mistral-desktop / mistral-gui),
  firefox (browser)

Opzioni:
  -v, --volume HOST:CONTAINER[:ro|rw]   Monta un volume extra del progetto sul disco (ripetibile)
  --cpus <N|all>                        Numero di core CPU per l'agente (default: tutti)
  --ram <SIZE|auto>                     Limite RAM per l'agente (es. 4g, 16g, 6144m, auto; alias: --mem)
                                        (non supera mai la RAM disponibile sull'host meno 1 GB di sicurezza)
  --gpu <auto|all|igpu|nvidia|none>     Accesso iGPU/GPU (default: auto)
  --display <auto|isolated|wayland|x11-unsafe|none>
                                        Modalità display grafico (default: auto -> Xephyr :99 isolato)
  --screen <WxH>                        Risoluzione monitor virtuale Xephyr (es. 1920x1080, default: auto)
  --fullscreen                          Avvia il monitor virtuale Xephyr a schermo intero
  --no-gui                              Equivale a --display none
  --audio <on|off|1|0>                  Abilita/disabilita uscita audio (default: on)
  --no-audio                            Disabilita completamente audio e microfono
  --mic [on|off|1|0]                    Abilita il microfono nel container (default: disabilitato)
  --no-mic                              Forza il microfono disabilitato (default)
  --clipboard [on|off|1|0]              Abilita/disabilita clipboard bidirezionale host <-> Docker (default: on)
  --no-clipboard                        Disabilita la sincronizzazione clipboard host <-> Docker
  --fw-profile <profilo>                Importa/attiva un profilo regole OpenSnitch da ./opensnitch-profiles:
                                          interattivo | disabilitato | solo-lan | solo-lan-ia |
                                          solo-internet | solo-provider-ia | solo-443-ipv4 | solo-api-ia
  -h, --help                            Mostra questo messaggio
EOF
}

detect_linux_distro_family() {
    local id="" id_like="" pretty="GNU/Linux"
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        id="${ID:-}"
        id_like="${ID_LIKE:-}"
        pretty="${PRETTY_NAME:-${NAME:-GNU/Linux}}"
    fi
    local combined=" ${id} ${id_like} "
    local family="unknown"
    case "${combined}" in
        *" ubuntu "*|*" debian "*|*" linuxmint "*|*" pop "*|*" kali "*)
            family="debian"
            ;;
        *" fedora "*|*" rhel "*|*" centos "*|*" rocky "*|*" almalinux "*)
            family="fedora"
            ;;
        *" arch "*|*" manjaro "*|*" endeavouros "*|*" cachyos "*|*" garuda "*)
            family="arch"
            ;;
        *" opensuse "*|*" suse "*|*" sles "*)
            family="suse"
            ;;
        *" alpine "*)
            family="alpine"
            ;;
    esac
    printf '%s|%s\n' "${family}" "${pretty}"
}

pkg_install_hint() {
    local family="$1"
    local dep="$2"
    case "${family}:${dep}" in
        debian:docker)  printf 'sudo apt update && sudo apt install -y docker.io docker-compose-v2 docker-buildx' ;;
        fedora:docker)  printf 'sudo dnf install -y docker docker-compose-plugin && sudo systemctl enable --now docker' ;;
        arch:docker)    printf 'sudo pacman -S --needed docker docker-compose && sudo systemctl enable --now docker' ;;
        suse:docker)    printf 'sudo zypper install -y docker docker-compose && sudo systemctl enable --now docker' ;;
        alpine:docker)  printf 'sudo apk add docker docker-cli-compose && sudo rc-update add docker default && sudo service docker start' ;;
        *:docker)       printf 'Installa Docker Engine + Docker Compose v2 dalla documentazione della tua distro' ;;

        debian:x11)     printf 'sudo apt install -y xauth x11-xserver-utils x11-utils' ;;
        fedora:x11)     printf 'sudo dnf install -y xorg-x11-xauth xrandr xdpyinfo' ;;
        arch:x11)       printf 'sudo pacman -S --needed xorg-xauth xorg-xrandr xorg-xdpyinfo' ;;
        suse:x11)       printf 'sudo zypper install -y xauth xrandr xdpyinfo' ;;
        alpine:x11)     printf 'sudo apk add xauth xrandr xdpyinfo' ;;
        *:x11)          printf 'Installa xauth, xrandr e xdpyinfo' ;;

        debian:git)     printf 'sudo apt install -y git curl' ;;
        fedora:git)     printf 'sudo dnf install -y git curl' ;;
        arch:git)       printf 'sudo pacman -S --needed git curl' ;;
        suse:git)       printf 'sudo zypper install -y git curl' ;;
        alpine:git)     printf 'sudo apk add git curl' ;;
        *:git)          printf 'Installa git e curl' ;;

        debian:nvidia)  printf 'sudo apt install -y nvidia-container-toolkit && sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker' ;;
        fedora:nvidia)  printf 'sudo dnf install -y nvidia-container-toolkit && sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker' ;;
        arch:nvidia)    printf 'sudo pacman -S --needed nvidia-container-toolkit && sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker' ;;
        suse:nvidia)    printf 'sudo zypper install -y nvidia-container-toolkit && sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker' ;;
        *:nvidia)       printf 'Installa nvidia-container-toolkit e configura il runtime Docker' ;;
    esac
}

check_host_dependencies() {
    local info family pretty
    info="$(detect_linux_distro_family)"
    family="${info%%|*}"
    pretty="${info#*|}"

    local missing_req=0
    local missing_opt=0

    echo "=================================================================="
    echo " 🩺 CONTROLLO DIPENDENZE HOST GNU/LINUX"
    echo "=================================================================="
    echo " Sistema rilevato : ${pretty} (famiglia: ${family})"
    echo " Kernel           : $(uname -sr)"
    echo " Sessione grafica : ${XDG_SESSION_TYPE:-n/d} (DISPLAY=${DISPLAY:-n/d}, WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-n/d})"
    echo "------------------------------------------------------------------"

    # 1. Docker Engine (obbligatorio)
    if command -v docker >/dev/null 2>&1; then
        echo " [OK]   docker ($(docker --version 2>/dev/null || echo presente))"
        if docker info >/dev/null 2>&1; then
            echo " [OK]   Docker daemon raggiungibile dall'utente corrente ($(id -un))"
        else
            echo " [FAIL] Docker daemon non avviato o permessi mancanti per $(id -un)"
            echo "        → Avvia Docker e aggiungi l'utente al gruppo docker:"
            echo "          sudo systemctl enable --now docker && sudo usermod -aG docker $(id -un) && newgrp docker"
            missing_req=$((missing_req + 1))
        fi
    else
        echo " [FAIL] docker non trovato (obbligatorio)"
        echo "        → $(pkg_install_hint "${family}" docker)"
        missing_req=$((missing_req + 1))
    fi

    # 2. Docker Compose v2 (obbligatorio)
    if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
        echo " [OK]   docker compose ($(docker compose version --short 2>/dev/null || echo v2))"
    else
        echo " [FAIL] docker compose (plugin v2) non trovato (obbligatorio)"
        echo "        → $(pkg_install_hint "${family}" docker)"
        missing_req=$((missing_req + 1))
    fi

    # 2b. Docker Buildx / BuildKit (consigliato su Ubuntu 24.04 per evitare il legacy builder deprecato)
    if command -v docker >/dev/null 2>&1 && docker buildx version >/dev/null 2>&1; then
        echo " [OK]   docker buildx ($(docker buildx version 2>/dev/null | head -n 1))"
    else
        echo " [WARN] docker buildx non rilevato (consigliato su Ubuntu 24.04 per build multi-layer affidabili)"
        echo "        → $(pkg_install_hint "${family}" docker)"
        missing_opt=$((missing_opt + 1))
    fi

    # 3. Moduli kernel firewall Fail-Closed (NFQUEUE / iptables)
    local has_nfq=0
    if grep -qE '^(nfnetlink_queue|xt_NFQUEUE)\b' /proc/modules 2>/dev/null || \
       [ -e /proc/net/netfilter/nfnetlink_queue ] || \
       modinfo nfnetlink_queue >/dev/null 2>&1; then
        has_nfq=1
    fi
    if [ "${has_nfq}" -eq 1 ]; then
        echo " [OK]   Supporto kernel NFQUEUE (nfnetlink_queue / xt_NFQUEUE)"
    else
        echo " [WARN] Modulo kernel nfnetlink_queue/xt_NFQUEUE non rilevato (richiesto da OpenSnitch)"
        echo "        → Prova: sudo modprobe nfnetlink_queue xt_NFQUEUE"
        missing_opt=$((missing_opt + 1))
    fi

    # 4. Strumenti X11/XWayland opzionali sull'host (xauth, xrandr, xdpyinfo)
    local missing_x11=()
    for bin in xauth xrandr xdpyinfo; do
        command -v "${bin}" >/dev/null 2>&1 || missing_x11+=("${bin}")
    done
    if [ "${#missing_x11[@]}" -eq 0 ]; then
        echo " [OK]   Utility X11/XWayland host (xauth, xrandr, xdpyinfo)"
    else
        echo " [WARN] Utility X11/XWayland mancanti sull'host: ${missing_x11[*]} (raccomandate per GUI/risoluzione auto)"
        echo "        → $(pkg_install_hint "${family}" x11)"
        missing_opt=$((missing_opt + 1))
    fi

    # 5. git & curl (opzionali)
    local missing_cli=()
    for bin in git curl; do
        command -v "${bin}" >/dev/null 2>&1 || missing_cli+=("${bin}")
    done
    if [ "${#missing_cli[@]}" -eq 0 ]; then
        echo " [OK]   git e curl presenti"
    else
        echo " [WARN] Strumenti CLI mancanti: ${missing_cli[*]}"
        echo "        → $(pkg_install_hint "${family}" git)"
        missing_opt=$((missing_opt + 1))
    fi

    # 6. GPU NVIDIA (solo se rilevata hardware NVIDIA)
    if [ -e /dev/nvidia0 ] || command -v nvidia-smi >/dev/null 2>&1; then
        if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
            echo " [OK]   Driver NVIDIA attivo ($(nvidia-smi -L 2>/dev/null | head -n 1))"
        else
            echo " [WARN] GPU NVIDIA presente ma nvidia-smi non risponde (riavvia dopo update driver; agent-box userà fallback iGPU/CPU)"
            missing_opt=$((missing_opt + 1))
        fi
        if command -v nvidia-ctk >/dev/null 2>&1 || command -v nvidia-container-cli >/dev/null 2>&1; then
            echo " [OK]   nvidia-container-toolkit presente"
            if [ -r /etc/nvidia-container-runtime/config.toml ] && ! grep -Eq '^[[:space:]]*no-cgroups[[:space:]]*=[[:space:]]*true' /etc/nvidia-container-runtime/config.toml; then
                echo " [INFO] Suggerimento stabilità GPU (systemd cgroups v2): imposta 'no-cgroups = true' in /etc/nvidia-container-runtime/config.toml"
                echo "        → sudo nvidia-ctk config --in-place --set nvidia-container-cli.no-cgroups=true && sudo systemctl restart docker"
            fi
        else
            echo " [WARN] nvidia-container-toolkit non trovato (opzionale per GPU NVIDIA nei container)"
            echo "        → $(pkg_install_hint "${family}" nvidia)"
            missing_opt=$((missing_opt + 1))
        fi
        if command -v systemctl >/dev/null 2>&1 && ! systemctl is-active --quiet nvidia-persistenced 2>/dev/null; then
            echo " [INFO] Servizio nvidia-persistenced non attivo (consigliato per evitare scollegamenti GPU in idle)"
            echo "        → sudo systemctl enable --now nvidia-persistenced"
        fi
    fi

    echo "------------------------------------------------------------------"
    if [ "${missing_req}" -eq 0 ]; then
        echo " Risultato: TUTTE le dipendenze obbligatorie sono soddisfatte! (avvisi opzionali: ${missing_opt})"
        echo "=================================================================="
        return 0
    else
        echo " Risultato: mancano ${missing_req} dipendenze obbligatorie (e ${missing_opt} opzionali)."
        echo "=================================================================="
        return 1
    fi
}

require_docker_ready() {
    if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
        echo "[agent-box] ERRORE: Docker Engine o Docker Compose v2 non pronti sull'host." >&2
        echo "[agent-box] Esegui './agent-box.sh check-deps' per vedere i comandi esatti per la tua distribuzione GNU/Linux." >&2
        exit 1
    fi
}

resolve_opensnitch_profile() {
    local req="$1"
    case "${req}" in
        0|interattivo|interactive|default|0-interattivo-default)
            printf '0-interattivo-default'
            ;;
        1|disabilitato|disabled|allow-all|1-disabilitato-allow-all)
            printf '1-disabilitato-allow-all'
            ;;
        2|solo-lan|lan|lan-only|2-solo-lan)
            printf '2-solo-lan'
            ;;
        3|solo-lan-ia|lan-ia|lan-ai|solo-lan-con-provider-ia|3-solo-lan-con-provider-ia)
            printf '3-solo-lan-con-provider-ia'
            ;;
        4|solo-internet|internet-no-lan|no-lan|4-solo-internet-no-lan)
            printf '4-solo-internet-no-lan'
            ;;
        5|solo-ia|solo-provider-ia|ai-only|ia|5-solo-provider-ia)
            printf '5-solo-provider-ia'
            ;;
        6|solo-443-ipv4|443-ipv4|443|only-443-ipv4|6-solo-443-ipv4)
            printf '6-solo-443-ipv4'
            ;;
        7|solo-api-ia|strict-ia|solo-api-ia-stretto|7-solo-api-ia-stretto)
            printf '7-solo-api-ia-stretto'
            ;;
        *)
            if [ -d "${SCRIPT_DIR}/opensnitch-profiles/${req}" ]; then
                printf '%s' "${req}"
            else
                return 1
            fi
            ;;
    esac
}

apply_opensnitch_profile() {
    local req="$1"
    local resolved
    if ! resolved="$(resolve_opensnitch_profile "${req}")"; then
        echo "[agent-box] ERRORE: profilo OpenSnitch '${req}' non trovato in ${SCRIPT_DIR}/opensnitch-profiles." >&2
        echo "[agent-box] Profili disponibili:" >&2
        ls -1 "${SCRIPT_DIR}/opensnitch-profiles" >&2
        exit 1
    fi
    mkdir -p "${SCRIPT_DIR}/opensnitch/rules"
    rm -f "${SCRIPT_DIR}/opensnitch/rules/"*.json
    cp -f "${SCRIPT_DIR}/opensnitch-profiles/${resolved}/"*.json "${SCRIPT_DIR}/opensnitch/rules/"
    echo "[agent-box] Profilo OpenSnitch attivato: ${resolved} ($(ls -1 "${SCRIPT_DIR}/opensnitch/rules/"*.json 2>/dev/null | wc -l) regole)"
}

dc() {
    if [ -f "${RUNTIME_OVERRIDE_FILE}" ]; then
        docker compose -f "${SCRIPT_DIR}/docker-compose.yml" -f "${RUNTIME_OVERRIDE_FILE}" "$@"
    else
        docker compose -f "${SCRIPT_DIR}/docker-compose.yml" "$@"
    fi
}

# Legge una variabile da un file .env senza espandere comandi arbitrari
read_env_var() {
    local file="$1"
    local key="$2"
    local val=""
    if [ -f "${file}" ]; then
        val="$(grep -E "^[[:space:]]*${key}=" "${file}" | tail -n1 | cut -d= -f2- || true)"
        # Rimuove eventuali spazi iniziali/finali e apici esterni
        val="${val#"${val%%[![:space:]]*}"}"
        val="${val%"${val##*[![:space:]]}"}"
        if [[ "${val}" =~ ^\"(.*)\"$ ]]; then
            val="${BASH_REMATCH[1]}"
        elif [[ "${val}" =~ ^\'(.*)\'$ ]]; then
            val="${BASH_REMATCH[1]}"
        fi
    fi
    printf '%s' "${val}"
}

# ==============================================================================
# 1. RILEVAMENTO AUTOMATICO UTENTE CORRENTE E SESSIONE WAYLAND / X11
# ==============================================================================
detect_user_and_display() {
    if [ "${EUID:-$(id -u)}" -eq 0 ] && [ -n "${SUDO_UID:-}" ]; then
        # Se lanciato con sudo, usa comunque l'utente desktop reale (non root!)
        export PUID="${SUDO_UID}"
        export PGID="${SUDO_GID:-$(id -g "${SUDO_USER}")}"
        export HOST_USER="${SUDO_USER}"
    else
        export PUID="$(id -u)"
        export PGID="$(id -g)"
        export HOST_USER="$(id -un)"
    fi

    export HOST_HOME="$(getent passwd "${HOST_USER}" 2>/dev/null | cut -d: -f6 || echo "${HOME:-/home/${HOST_USER}}")"
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/${PUID}}"

    # Verifica che Docker sia raggiungibile e controlla eventuale modalità rootless
    if ! docker info >/dev/null 2>&1; then
        echo "[agent-box] ERRORE: impossibile comunicare con il demone Docker."
        echo "[agent-box] Verifica che Docker sia avviato e che l'utente ${HOST_USER} appartenga al gruppo 'docker'."
        exit 1
    fi
    if docker info -f '{{.SecurityOptions}}' 2>/dev/null | grep -q 'rootless'; then
        echo "[agent-box] ATTENZIONE: Docker Rootless rilevato. I bind-mount di ${XDG_RUNTIME_DIR} potrebbero avere permessi incompatibili."
    fi

    # Auto-rileva socket Wayland in /run/user/<UID>/wayland-* se non esportato
    if [ -z "${WAYLAND_DISPLAY:-}" ] && [ -d "${XDG_RUNTIME_DIR}" ]; then
        for wsock in "${XDG_RUNTIME_DIR}"/wayland-[0-9]*; do
            if [ -S "${wsock}" ]; then
                export WAYLAND_DISPLAY="$(basename "${wsock}")"
                break
            fi
        done
    fi

    # Auto-rileva socket X11/XWayland in /tmp/.X11-unix/X* se DISPLAY non è impostato
    if [ -z "${DISPLAY:-}" ] && [ -d /tmp/.X11-unix ]; then
        for xsock in /tmp/.X11-unix/X*; do
            if [ -S "${xsock}" ]; then
                local xnum="${xsock#/tmp/.X11-unix/X}"
                export DISPLAY=":${xnum}"
                break
            fi
        done
    fi
    export DISPLAY="${DISPLAY:-:0}"

    # Seleziona automaticamente il backend grafico Qt5 (Wayland nativo con fallback XWayland)
    if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}" ]; then
        export XDG_SESSION_TYPE="wayland"
        export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-wayland;xcb}"
    else
        export XDG_SESSION_TYPE="x11"
        export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-xcb}"
    fi

    # Rifiuta categoricamente symlink sulle directory di stato top-level (anti-symlink TOCTOU anche sotto sudo)
    local top_state_path
    for top_state_path in \
        "${SCRIPT_DIR}/.env" \
        "${SCRIPT_DIR}/hosts" \
        "${SCRIPT_DIR}/workspace" \
        "${SCRIPT_DIR}/agent-home" \
        "${SCRIPT_DIR}/ollama-data" \
        "${SCRIPT_DIR}/certs" \
        "${SCRIPT_DIR}/opensnitch" \
        "${RUNTIME_DIR}"; do
        if [ -L "${top_state_path}" ]; then
            echo "[agent-box] 🛑 BLOCCO SICUREZZA: '${top_state_path}' è un link simbolico non consentito!" >&2
            exit 1
        fi
    done

    # Prepara le cartelle persistenti (tutte dentro la cartella del progetto) e la directory del socket condiviso
    mkdir -p \
        "${SCRIPT_DIR}/workspace" \
        "${SCRIPT_DIR}/agent-home" \
        "${SCRIPT_DIR}/ollama-data" \
        "${SCRIPT_DIR}/certs" \
        "${SCRIPT_DIR}/opensnitch/rules" \
        "${SCRIPT_DIR}/opensnitch/ui-config" \
        "${SCRIPT_DIR}/opensnitch/socket" \
        "${RUNTIME_DIR}" \
        "${RUNTIME_DIR}/audio" \
        "${RUNTIME_DIR}/ipc" \
        "${RUNTIME_DIR}/x11-isolated"
    chmod 0700 \
        "${SCRIPT_DIR}/agent-home" \
        "${SCRIPT_DIR}/ollama-data" \
        "${SCRIPT_DIR}/certs" \
        "${SCRIPT_DIR}/opensnitch" \
        "${SCRIPT_DIR}/opensnitch/rules" \
        "${SCRIPT_DIR}/opensnitch/ui-config" \
        "${SCRIPT_DIR}/opensnitch/socket" \
        "${RUNTIME_DIR}" \
        "${RUNTIME_DIR}/audio" \
        "${RUNTIME_DIR}/ipc" \
        "${RUNTIME_DIR}/x11-isolated" 2>/dev/null || true
    # Pre-crea i FIFO audio una sola volta (rifiuta e ricrea se qualcuno avesse messo un symlink/file regolare)
    if [ -L "${RUNTIME_DIR}/audio/playback.fifo" ] || [ ! -p "${RUNTIME_DIR}/audio/playback.fifo" ]; then
        rm -f "${RUNTIME_DIR}/audio/playback.fifo"
        mkfifo "${RUNTIME_DIR}/audio/playback.fifo"
    fi
    if [ -L "${RUNTIME_DIR}/audio/capture.fifo" ] || [ ! -p "${RUNTIME_DIR}/audio/capture.fifo" ]; then
        rm -f "${RUNTIME_DIR}/audio/capture.fifo"
        mkfifo "${RUNTIME_DIR}/audio/capture.fifo"
    fi
    chmod 0600 "${RUNTIME_DIR}/audio/playback.fifo" "${RUNTIME_DIR}/audio/capture.fifo" 2>/dev/null || true

    # Inizializza ./hosts modificabile se non esiste ancora
    if [ ! -f "${SCRIPT_DIR}/hosts" ]; then
        cat <<'EOF' > "${SCRIPT_DIR}/hosts"
127.0.0.1 localhost agent-box
::1 localhost ip6-localhost ip6-loopback
EOF
    fi

    # Ripara automaticamente eventuali file/cartelle creati con UID/GID diverso (es. root o 1000 da docker compose diretto)
    local need_chown=0
    if [ ! -w "${SCRIPT_DIR}/agent-home" ] || \
       [ -n "$(find "${SCRIPT_DIR}/agent-home" "${SCRIPT_DIR}/opensnitch/ui-config" "${RUNTIME_DIR}" \( -not -uid "${PUID}" -o -not -gid "${PGID}" \) -print -quit 2>/dev/null || true)" ]; then
        need_chown=1
    fi
    if [ "${need_chown}" -eq 1 ]; then
        echo "[agent-box] Allineamento permessi cartelle locali a ${HOST_USER} (${PUID}:${PGID})..."
        if [ "${EUID:-$(id -u)}" -eq 0 ]; then
            chown -RPh "${PUID}:${PGID}" \
                "${SCRIPT_DIR}/agent-home" \
                "${SCRIPT_DIR}/opensnitch/ui-config" \
                "${SCRIPT_DIR}/opensnitch/socket" \
                "${RUNTIME_DIR}" \
                "${SCRIPT_DIR}/hosts" 2>/dev/null || true
            chmod 0700 "${SCRIPT_DIR}/opensnitch/socket" "${RUNTIME_DIR}" 2>/dev/null || true
        else
            local helper_img=""
            for candidate_img in agent-box-firewall:local agent-box-ui:local ubuntu:26.04; do
                if docker image inspect "${candidate_img}" >/dev/null 2>&1; then
                    helper_img="${candidate_img}"
                    break
                fi
            done
            if [ -n "${helper_img}" ]; then
                # Sicurezza anti-symlink: monta SOLO le singole cartelle dati (mai SCRIPT_DIR intero) e usa chown -RPh
                docker run --rm -u 0:0 \
                    -v "${SCRIPT_DIR}/agent-home:/fix/agent-home" \
                    -v "${SCRIPT_DIR}/opensnitch/ui-config:/fix/ui-config" \
                    -v "${SCRIPT_DIR}/opensnitch/socket:/fix/socket" \
                    -v "${RUNTIME_DIR}:/fix/runtime" \
                    --entrypoint /bin/sh "${helper_img}" -c \
                    "chown -RPh ${PUID}:${PGID} /fix/agent-home /fix/ui-config /fix/socket /fix/runtime 2>/dev/null || true; chmod 0700 /fix/socket /fix/runtime 2>/dev/null || true"
            fi
        fi
    fi

    # Sincronizza PUID e PGID in .env (ignorato da git, permessi 0600 per proteggere le API key)
    if [ ! -f "${SCRIPT_DIR}/.env" ] && [ -f "${SCRIPT_DIR}/.env.example" ]; then
        cp "${SCRIPT_DIR}/.env.example" "${SCRIPT_DIR}/.env"
    fi
    if [ -f "${SCRIPT_DIR}/.env" ]; then
        chmod 0600 "${SCRIPT_DIR}/.env" 2>/dev/null || true
        if grep -qE '^PUID=' "${SCRIPT_DIR}/.env"; then
            sed -i "s/^PUID=.*/PUID=${PUID}/" "${SCRIPT_DIR}/.env"
        else
            printf '\nPUID=%s\n' "${PUID}" >> "${SCRIPT_DIR}/.env"
        fi
        if grep -qE '^PGID=' "${SCRIPT_DIR}/.env"; then
            sed -i "s/^PGID=.*/PGID=${PGID}/" "${SCRIPT_DIR}/.env"
        else
            printf 'PGID=%s\n' "${PGID}" >> "${SCRIPT_DIR}/.env"
        fi
    fi

    # Copia il cookie Xauthority attivo (XWayland / X11) dentro opensnitch/socket/.Xauthority
    # e una copia isolata in .runtime/.Xauthority per il container agent
    local xauth_src=""
    if [ -n "${XAUTHORITY:-}" ] && [ -r "${XAUTHORITY}" ]; then
        xauth_src="${XAUTHORITY}"
    else
        for candidate in \
            "${XDG_RUNTIME_DIR}"/.mutter-Xwaylandauth.* \
            "${XDG_RUNTIME_DIR}"/xauth_* \
            "${XDG_RUNTIME_DIR}"/.Xauthority \
            /tmp/xauth_* \
            "${HOST_HOME}/.Xauthority"; do
            if [ -r "${candidate}" ]; then
                xauth_src="${candidate}"
                break
            fi
        done
    fi

    if [ -n "${xauth_src}" ]; then
        cp -f "${xauth_src}" "${SCRIPT_DIR}/opensnitch/socket/.Xauthority" 2>/dev/null || true
        chmod 0600 "${SCRIPT_DIR}/opensnitch/socket/.Xauthority" 2>/dev/null || true

        rm -f "${RUNTIME_DIR}/.Xauthority"
        if command -v xauth >/dev/null 2>&1; then
            xauth -f "${xauth_src}" nlist 2>/dev/null | sed -e 's/^..../ffff/' | xauth -f "${RUNTIME_DIR}/.Xauthority" nmerge - >/dev/null 2>&1 || cp -f "${xauth_src}" "${RUNTIME_DIR}/.Xauthority" 2>/dev/null || true
        else
            cp -f "${xauth_src}" "${RUNTIME_DIR}/.Xauthority" 2>/dev/null || true
        fi
        chmod 0600 "${RUNTIME_DIR}/.Xauthority" 2>/dev/null || true
    else
        touch "${SCRIPT_DIR}/opensnitch/socket/.Xauthority" "${RUNTIME_DIR}/.Xauthority"
        chmod 0600 "${SCRIPT_DIR}/opensnitch/socket/.Xauthority" "${RUNTIME_DIR}/.Xauthority" 2>/dev/null || true
    fi

    # Copia il cookie PulseAudio dell'host (se presente) in .runtime/pulse-cookie SOLO per opensnitch-ui
    if [ -r "${HOST_HOME}/.config/pulse/cookie" ]; then
        cp -f "${HOST_HOME}/.config/pulse/cookie" "${RUNTIME_DIR}/pulse-cookie" 2>/dev/null || true
        chmod 0600 "${RUNTIME_DIR}/pulse-cookie" 2>/dev/null || true
    else
        touch "${RUNTIME_DIR}/pulse-cookie"
        chmod 0600 "${RUNTIME_DIR}/pulse-cookie" 2>/dev/null || true
    fi

    # Autorizza l'utente locale su XWayland/X11 se xhost è installato
    if command -v xhost >/dev/null 2>&1 && [ -n "${DISPLAY:-}" ]; then
        xhost "+SI:localuser:${HOST_USER}" >/dev/null 2>&1 || true
    fi
}

# ==============================================================================
# 2. VERIFICA E BUILD AUTOMATICO CON UID/GID DELL'UTENTE CORRENTE
# ==============================================================================
ensure_images_match_user() {
    local expected_base="ubuntu26.04"
    local ui_uid ui_base ui_ver agent_uid agent_base agent_gui fw_base
    ui_uid="$(docker inspect -f '{{index .Config.Labels "agentbox.uid"}}' agent-box-ui:local 2>/dev/null || true)"
    ui_base="$(docker inspect -f '{{index .Config.Labels "agentbox.base"}}' agent-box-ui:local 2>/dev/null || true)"
    ui_ver="$(docker inspect -f '{{index .Config.Labels "agentbox.version"}}' agent-box-ui:local 2>/dev/null || true)"
    agent_uid="$(docker inspect -f '{{index .Config.Labels "agentbox.uid"}}' agent-box-agent:local 2>/dev/null || true)"
    agent_base="$(docker inspect -f '{{index .Config.Labels "agentbox.base"}}' agent-box-agent:local 2>/dev/null || true)"
    agent_gui="$(docker inspect -f '{{index .Config.Labels "agentbox.gui"}}' agent-box-agent:local 2>/dev/null || true)"
    fw_base="$(docker inspect -f '{{index .Config.Labels "agentbox.base"}}' agent-box-firewall:local 2>/dev/null || true)"

    if [ "${ui_uid}" != "${PUID}" ] || [ "${ui_base}" != "${expected_base}" ] || [ "${ui_ver}" != "6" ] || \
       [ "${agent_uid}" != "${PUID}" ] || [ "${agent_base}" != "${expected_base}" ] || \
       [ "${agent_gui}" != "9" ] || [ "${fw_base}" != "${expected_base}" ]; then
        echo "[agent-box] Build automatico immagini Ubuntu 26.04 per ${HOST_USER} (UID=${PUID}, GID=${PGID})..."
        docker compose -f "${SCRIPT_DIR}/docker-compose.yml" build \
            --build-arg PUID="${PUID}" \
            --build-arg PGID="${PGID}"
    fi
    # Difesa in profondità: assicura che nessun file in ./agent-home conservi bit SUID/SGID sull'host
    find "${SCRIPT_DIR}/agent-home" -perm /6000 -type f -exec chmod a-s {} + 2>/dev/null || true
}

validate_safe_host_mount() {
    local raw_path="$1"
    local label="$2"
    local resolved
    resolved="$(realpath -m "${raw_path}")"

    # Blocca categoricamente socket Docker, rootfs host, directory di sistema, segreti utente (inclusi Snap/Flatpak/dotfiles) e directory interna di agent-box
    case "${resolved}" in
        /|/home|/root|/root/*|/etc|/etc/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/boot|/boot/*|/run|/run/*|/var|/var/*|/tmp/.X11-unix|/tmp/.X11-unix/*|*/docker.sock)
            echo "[agent-box] 🛑 BLOCCO SICUREZZA: impossibile montare '${resolved}' (${label}) nella sandbox!" >&2
            exit 1
            ;;
        "${HOST_HOME}"|\
        "${HOST_HOME}/.ssh"|"${HOST_HOME}/.ssh/"*|\
        "${HOST_HOME}/.gnupg"|"${HOST_HOME}/.gnupg/"*|\
        "${HOST_HOME}/.aws"|"${HOST_HOME}/.aws/"*|\
        "${HOST_HOME}/.azure"|"${HOST_HOME}/.azure/"*|\
        "${HOST_HOME}/.gcloud"|"${HOST_HOME}/.gcloud/"*|\
        "${HOST_HOME}/.kube"|"${HOST_HOME}/.kube/"*|\
        "${HOST_HOME}/.docker"|"${HOST_HOME}/.docker/"*|\
        "${HOST_HOME}/.pki"|"${HOST_HOME}/.pki/"*|\
        "${HOST_HOME}/.password-store"|"${HOST_HOME}/.password-store/"*|\
        "${HOST_HOME}/.mozilla"|"${HOST_HOME}/.mozilla/"*|\
        "${HOST_HOME}/.thunderbird"|"${HOST_HOME}/.thunderbird/"*|\
        "${HOST_HOME}/.config"|"${HOST_HOME}/.config/"*|\
        "${HOST_HOME}/.local"|"${HOST_HOME}/.local/"*|\
        "${HOST_HOME}/.var"|"${HOST_HOME}/.var/"*|\
        "${HOST_HOME}/snap"|"${HOST_HOME}/snap/"*|\
        "${HOST_HOME}/.kde"|"${HOST_HOME}/.kde/"*|\
        "${HOST_HOME}/.claude"|"${HOST_HOME}/.claude/"*|"${HOST_HOME}/.claude.json"|\
        "${HOST_HOME}/.codex"|"${HOST_HOME}/.codex/"*|\
        "${HOST_HOME}/.gemini"|"${HOST_HOME}/.gemini/"*|\
        "${HOST_HOME}/.opencode"|"${HOST_HOME}/.opencode/"*|\
        "${HOST_HOME}/.pi"|"${HOST_HOME}/.pi/"*|\
        "${HOST_HOME}/.hermes"|"${HOST_HOME}/.hermes/"*|\
        "${HOST_HOME}/.mistral"|"${HOST_HOME}/.mistral/"*|\
        "${HOST_HOME}/.ollama"|"${HOST_HOME}/.ollama/"*|\
        "${HOST_HOME}/.huggingface"|"${HOST_HOME}/.huggingface/"*|\
        "${HOST_HOME}/.bashrc"|"${HOST_HOME}/.bash_profile"|"${HOST_HOME}/.bash_logout"|"${HOST_HOME}/.profile"|\
        "${HOST_HOME}/.zshrc"|"${HOST_HOME}/.zprofile"|"${HOST_HOME}/.zshenv"|\
        "${HOST_HOME}/.Xauthority"|"${HOST_HOME}/.ICEauthority"|\
        "${HOST_HOME}/.netrc"|"${HOST_HOME}/.git-credentials"|"${HOST_HOME}/.npmrc"|"${HOST_HOME}/.pypirc"|"${HOST_HOME}/.bash_history"|"${HOST_HOME}/.zsh_history")
            echo "[agent-box] 🛑 BLOCCO SICUREZZA: impossibile esporre '${resolved}' (${label}) alla sandbox (contiene dati personali, sessioni browser Snap/Flatpak o credenziali dell'host)!" >&2
            echo "[agent-box]    Monta solo una specifica sottocartella di progetto." >&2
            exit 1
            ;;
        "${SCRIPT_DIR}"|"${SCRIPT_DIR}/.env"|"${SCRIPT_DIR}/.env.example"|"${SCRIPT_DIR}/agent-box.sh"|"${SCRIPT_DIR}/docker-compose.yml"|"${SCRIPT_DIR}/hosts"|\
        "${SCRIPT_DIR}/.git"|"${SCRIPT_DIR}/.git/"*|\
        "${SCRIPT_DIR}/agent-home"|"${SCRIPT_DIR}/agent-home/"*|\
        "${SCRIPT_DIR}/ollama-data"|"${SCRIPT_DIR}/ollama-data/"*|\
        "${SCRIPT_DIR}/certs"|"${SCRIPT_DIR}/certs/"*|\
        "${SCRIPT_DIR}/opensnitch"|"${SCRIPT_DIR}/opensnitch/"*|\
        "${SCRIPT_DIR}/opensnitch-profiles"|"${SCRIPT_DIR}/opensnitch-profiles/"*|\
        "${SCRIPT_DIR}/.runtime"|"${SCRIPT_DIR}/.runtime/"*|\
        "${SCRIPT_DIR}/firewall"|"${SCRIPT_DIR}/firewall/"*|\
        "${SCRIPT_DIR}/ui"|"${SCRIPT_DIR}/ui/"*|\
        "${SCRIPT_DIR}/agent"|"${SCRIPT_DIR}/agent/"*)
            echo "[agent-box] 🛑 BLOCCO SICUREZZA: impossibile montare '${resolved}' (${label}) dentro l'agente (protezione integrità sandbox/firewall)!" >&2
            exit 1
            ;;
    esac
}

# Valida una specifica di volume extra HOST:CONTAINER[:ro|rw] (anti-YAML-injection, host mount safety e protezione path di sistema container)
# Stampa la riga normalizzata "host_real:cont_norm:mode" su stdout, oppure ritorna errore / esce con blocco di sicurezza.
validate_extra_volume_spec() {
    local vspec="$1"
    local label="${2:-volume extra}"
    [ -z "${vspec}" ] && return 1

    if printf '%s' "${vspec}" | LC_ALL=C grep -qE '["'\''\\[:cntrl:]]'; then
        echo "[agent-box] 🛑 BLOCCO SICUREZZA: caratteri non consentiti in ${label} ('${vspec}')!" >&2
        exit 1
    fi

    local host_p="" cont_p="" mode_p="" extra_p=""
    IFS=':' read -r host_p cont_p mode_p extra_p <<< "${vspec}"
    if [ -z "${host_p}" ] || [ -z "${cont_p}" ] || [ -n "${extra_p}" ]; then
        echo "[agent-box] 🛑 BLOCCO SICUREZZA: formato volume non valido '${vspec}' (atteso HOST:CONTAINER[:ro|rw])!" >&2
        exit 1
    fi
    if [ -n "${mode_p}" ] && [ "${mode_p}" != "ro" ] && [ "${mode_p}" != "rw" ]; then
        echo "[agent-box] 🛑 BLOCCO SICUREZZA: modalità volume '${mode_p}' non consentita (usa solo 'ro' o 'rw')!" >&2
        exit 1
    fi
    case "${cont_p}" in
        /*) ;;
        *)
            echo "[agent-box] 🛑 BLOCCO SICUREZZA: il path nel container '${cont_p}' deve essere assoluto!" >&2
            exit 1
            ;;
    esac
    local norm_cont
    norm_cont="$(realpath -m "${cont_p}")"
    case "${norm_cont}" in
        /|/bin|/bin/*|/sbin|/sbin/*|/usr|/usr/*|/lib|/lib/*|/lib64|/lib64/*|/opt|/opt/*|/etc|/etc/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*|/tmp|/workspace|/home|/home/agent|/home/agent/.bashrc|/home/agent/.bash_profile|/home/agent/.profile|/home/agent/.local|/home/agent/.local/*)
            echo "[agent-box] 🛑 BLOCCO SICUREZZA: impossibile montare un volume sopra il path riservato del container '${norm_cont}'!" >&2
            exit 1
            ;;
    esac

    if [[ "${host_p}" == "~/"* ]]; then
        host_p="${HOST_HOME}/${host_p#~/}"
    elif [ "${host_p}" = "~" ]; then
        host_p="${HOST_HOME}"
    fi
    host_p="$(realpath -m "${host_p}")"
    validate_safe_host_mount "${host_p}" "${label}"

    printf '%s:%s:%s\n' "${host_p}" "${norm_cont}" "${mode_p:-rw}"
}
generate_runtime_override() {
    local gpu_mode="$1"
    local display_mode="$2"
    local shm_size="$3"
    local audio_mode="$4"
    local mic_mode="$5"
    shift 5
    local extra_volumes=("$@")

    local enable_audio=1
    case "${audio_mode}" in
        0|off|false|none|no)
            enable_audio=0
            ;;
        *)
            enable_audio=1
            ;;
    esac

    local enable_mic=0
    case "${mic_mode}" in
        1|on|true|yes)
            enable_mic=1
            enable_audio=1
            ;;
        *)
            enable_mic=0
            ;;
    esac

    local has_wayland=0
    if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}" ]; then
        has_wayland=1
    fi
    local has_x11=0
    if [ -d /tmp/.X11-unix ]; then
        has_x11=1
    fi

    # Risolvi modalità display effettiva (sicura di default: Wayland-only oppure Xephyr :99 isolato)
    local use_wayland=0
    local use_xephyr=0
    local use_x11_unsafe=0
    local sess_type="x11"
    local qt_plat="xcb"
    local gdk_back="x11"
    local electron_hint="x11"
    local moz_wayland="0"
    local sdl_driver="x11"
    local host_disp_num="${DISPLAY#:}"
    host_disp_num="${host_disp_num%%.*}"
    host_disp_num="${host_disp_num:-0}"

    case "${display_mode}" in
        none|0|off|false)
            ;;
        wayland|wayland-unsafe)
            if [ "${has_wayland}" -eq 1 ]; then
                echo "[agent-box] ⚠️  ATTENZIONE SICUREZZA: modalità '${display_mode}' espone il socket Wayland primario dell'host all'agente (su wlroots/KDE alcuni protocolli consentono clipboard/screencopy/input virtuale). Consigliato '--display isolated' (default)." >&2
                use_wayland=1
                sess_type="wayland"
                qt_plat="wayland"
                gdk_back="wayland"
                electron_hint="wayland"
                moz_wayland="1"
                sdl_driver="wayland"
            else
                echo "[agent-box] ATTENZIONE: --display ${display_mode} richiesto ma socket Wayland non trovato in ${XDG_RUNTIME_DIR}." >&2
            fi
            ;;
        isolated|xephyr|x11|xwayland)
            use_xephyr=1
            ;;
        x11-unsafe|xwayland-unsafe)
            if [ "${has_x11}" -eq 1 ]; then
                echo "[agent-box] ⚠️  ATTENZIONE SICUREZZA: modalità '${display_mode}' attiva! L'agente può vedere gli schermi X11 dell'host." >&2
                use_x11_unsafe=1
            else
                echo "[agent-box] ATTENZIONE: --display ${display_mode} richiesto ma /tmp/.X11-unix non trovato." >&2
            fi
            ;;
        auto|*)
            if [ "${has_x11}" -eq 1 ]; then
                # Sia su X11 che su Wayland/XWayland usiamo il monitor virtuale isolato Xephyr (:99):
                # blocca screenshot/keylog/input-injection sull'host e consente xdotool/xrandr dentro il monitor virtuale
                use_xephyr=1
            else
                # Fail-Closed: NON fare fallback silenzioso sul socket Wayland primario dell'host!
                echo "[agent-box] AVVISO: X11/XWayland (/tmp/.X11-unix) non rilevato; per sicurezza la GUI dell'agente resta disabilitata (installa XWayland per usare il monitor virtuale isolato :99)." >&2
            fi
            ;;
    esac

    # Risolvi dispositivi GPU / iGPU
    local devices_list=()
    local group_gids=()
    local enable_igpu=0
    local enable_nvidia=0
    local has_nvidia_runtime=0

    if ( [ -e /dev/nvidia0 ] || command -v nvidia-smi >/dev/null 2>&1 ) && \
       docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q 'nvidia'; then
        if ! command -v nvidia-smi >/dev/null 2>&1 || nvidia-smi >/dev/null 2>&1; then
            has_nvidia_runtime=1
        else
            echo "[agent-box] ATTENZIONE: GPU NVIDIA rilevata ma 'nvidia-smi' fallisce (probabile aggiornamento driver in attesa di riavvio del PC)." >&2
            echo "[agent-box] Fallback automatico su iGPU/CPU. Riavvia il PC per riattivare la GPU NVIDIA." >&2
        fi
    fi

    case "${gpu_mode}" in
        none|0|off|false)
            ;;
        igpu)
            enable_igpu=1
            ;;
        nvidia)
            if [ "${has_nvidia_runtime}" -eq 1 ]; then
                enable_nvidia=1
            else
                echo "[agent-box] ATTENZIONE: --gpu nvidia richiesto ma runtime NVIDIA Docker non rilevato."
            fi
            ;;
        all)
            enable_igpu=1
            if [ "${has_nvidia_runtime}" -eq 1 ]; then
                enable_nvidia=1
            fi
            ;;
        auto|*)
            enable_igpu=1
            if [ "${has_nvidia_runtime}" -eq 1 ]; then
                enable_nvidia=1
            fi
            ;;
    esac

    if [ "${enable_nvidia}" -eq 1 ]; then
        # Dichiara esplicitamente i device /dev/nvidia* anche nello spec OCI (devices:):
        # impedisce a systemd (cgroups v2) di revocare la GPU al container durante i daemon-reload
        # in background (causa tipica di "Failed to initialize NVML: Unknown Error" dopo ore di uptime).
        for nv_dev in /dev/nvidia[0-9]* /dev/nvidiactl /dev/nvidia-uvm /dev/nvidia-uvm-tools /dev/nvidia-modeset /dev/nvidia-caps/nvidia-cap*; do
            if [ -c "${nv_dev}" ]; then
                devices_list+=("${nv_dev}:${nv_dev}")
            fi
        done
    fi

    if [ "${enable_igpu}" -eq 1 ]; then
        if [ -d /dev/dri ]; then
            devices_list+=("/dev/dri:/dev/dri")
            while IFS= read -r gid; do
                [ -n "${gid}" ] && [ "${gid}" != "0" ] && group_gids+=("${gid}")
            done < <(find /dev/dri -maxdepth 1 -type c -exec stat -c '%g' {} + 2>/dev/null | sort -u || true)
        fi
        if [ -e /dev/kfd ]; then
            devices_list+=("/dev/kfd:/dev/kfd")
            local kfd_gid
            kfd_gid="$(stat -c '%g' /dev/kfd 2>/dev/null || true)"
            [ -n "${kfd_gid}" ] && [ "${kfd_gid}" != "0" ] && group_gids+=("${kfd_gid}")
        fi
    fi

    # Audio / Microfono: completamente isolati tramite bridge FIFO PCM unidirezionali in /run/agent-audio
    # (nessun accesso diretto a /dev/snd/* né al socket PulseAudio/PipeWire dell'host da parte di agent)

    # Deduplica GIDs
    local unique_gids=()
    if [ "${#group_gids[@]}" -gt 0 ]; then
        while IFS= read -r g; do
            [ -n "${g}" ] && unique_gids+=("${g}")
        done < <(printf '%s\n' "${group_gids[@]}" | sort -u)
    fi

    # Sanitizzazione rigorosa parametri inseriti nel file YAML override (anti-YAML-injection)
    if ! printf '%s\n' "${shm_size}" | grep -Eq '^[0-9]+[bkmgBKMG]?$'; then
        shm_size="512m"
    fi
    if ! printf '%s\n' "${AGENT_SCREEN_SIZE:-1600x900}" | grep -Eq '^[0-9]{3,5}x[0-9]{3,5}$'; then
        export AGENT_SCREEN_SIZE="1600x900"
    fi

    # Scrivi il file YAML override
    {
        echo "services:"

        if [ "${use_xephyr}" -eq 1 ]; then
            echo "  opensnitch-ui:"
            echo "    environment:"
            echo "      - \"AGENT_XEPHYR_ENABLED=1\""
            echo "      - \"AGENT_XEPHYR_DISPLAY=:99\""
            echo "      - \"AGENT_SCREEN_SIZE=${AGENT_SCREEN_SIZE:-1600x900}\""
            echo "      - \"AGENT_FULLSCREEN=${AGENT_FULLSCREEN:-0}\""
            echo "    volumes:"
            echo "      - \"${RUNTIME_DIR}/x11-isolated:/tmp/.X11-unix:rw\""
            if [ -S "/tmp/.X11-unix/X${host_disp_num}" ]; then
                echo "      - \"/tmp/.X11-unix/X${host_disp_num}:/tmp/.X11-unix/X${host_disp_num}:ro\""
            fi
            if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}" ]; then
                echo "      - \"${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}:/run/user/${PUID}/${WAYLAND_DISPLAY}:rw\""
            fi
            if [ -S "${XDG_RUNTIME_DIR}/pulse/native" ]; then
                echo "      - \"${XDG_RUNTIME_DIR}/pulse/native:/run/user/${PUID}/pulse/native:rw\""
            fi
            if [ -S "${XDG_RUNTIME_DIR}/bus" ]; then
                echo "      - \"${XDG_RUNTIME_DIR}/bus:/run/user/${PUID}/bus:rw\""
            fi
        elif [ -S "${XDG_RUNTIME_DIR}/pulse/native" ] || [ -S "${XDG_RUNTIME_DIR}/bus" ] || \
             { [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}" ]; }; then
            echo "  opensnitch-ui:"
            echo "    volumes:"
            if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}" ]; then
                echo "      - \"${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}:/run/user/${PUID}/${WAYLAND_DISPLAY}:rw\""
            fi
            if [ -S "${XDG_RUNTIME_DIR}/pulse/native" ]; then
                echo "      - \"${XDG_RUNTIME_DIR}/pulse/native:/run/user/${PUID}/pulse/native:rw\""
            fi
            if [ -S "${XDG_RUNTIME_DIR}/bus" ]; then
                echo "      - \"${XDG_RUNTIME_DIR}/bus:/run/user/${PUID}/bus:rw\""
            fi
        fi

        echo "  agent:"
        echo "    shm_size: \"${shm_size}\""
        echo "    tmpfs:"
        echo "      - /run/user/${PUID}:rw,noexec,nosuid,nodev,size=32m,uid=${PUID},gid=${PGID},mode=0700"

        # Volumi extra e socket grafici
        local vol_lines=()
        local parsed_vol host_only
        for vspec in "${extra_volumes[@]}"; do
            [ -z "${vspec}" ] && continue
            parsed_vol="$(validate_extra_volume_spec "${vspec}" "volume extra")"
            host_only="${parsed_vol%%:*}"
            if [ ! -e "${host_only}" ]; then
                mkdir -p "${host_only}"
            fi
            vol_lines+=("${parsed_vol}")
        done

        # Espone il FIFO del microfono (in sola lettura) SOLO quando l'utente ha abilitato esplicitamente --mic / AGENT_MIC=1
        if [ "${enable_mic}" -eq 1 ]; then
            vol_lines+=("${RUNTIME_DIR}/audio/capture.fifo:/run/agent-audio/capture.fifo:ro")
        fi

        if [ "${use_xephyr}" -eq 1 ]; then
            vol_lines+=("${RUNTIME_DIR}/x11-isolated:/tmp/.X11-unix:ro")
        elif [ "${use_x11_unsafe}" -eq 1 ]; then
            vol_lines+=("/tmp/.X11-unix:/tmp/.X11-unix:ro")
            vol_lines+=("${RUNTIME_DIR}/.Xauthority:/tmp/.Xauthority-host:ro")
        fi
        if [ "${use_wayland}" -eq 1 ]; then
            vol_lines+=("${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}:/run/user/${PUID}/${WAYLAND_DISPLAY}:rw")
        fi

        if [ "${#vol_lines[@]}" -gt 0 ]; then
            echo "    volumes:"
            for vl in "${vol_lines[@]}"; do
                echo "      - \"${vl}\""
            done
        fi

        if [ "${#devices_list[@]}" -gt 0 ]; then
            echo "    devices:"
            for dev in "${devices_list[@]}"; do
                echo "      - \"${dev}\""
            done
        fi

        if [ "${#unique_gids[@]}" -gt 0 ]; then
            echo "    group_add:"
            for gid in "${unique_gids[@]}"; do
                echo "      - \"${gid}\""
            done
        fi

        if [ "${enable_nvidia}" -eq 1 ]; then
            cat <<'EOF'
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu, graphics, utility, compute, display]
EOF
        fi

        # Variabili d'ambiente grafiche, GPU e Audio/Microfono
        local env_lines=()
        env_lines+=("AGENT_AUDIO=${enable_audio}")
        env_lines+=("AGENT_MIC=${enable_mic}")
        env_lines+=("AGENT_XEPHYR_ENABLED=${use_xephyr}")
        if [ "${enable_audio}" -eq 1 ]; then
            env_lines+=("PULSE_SERVER=unix:/run/user/${PUID}/pulse/native")
        fi
        if [ "${use_xephyr}" -eq 1 ] || [ "${use_x11_unsafe}" -eq 1 ] || [ "${use_wayland}" -eq 1 ]; then
            env_lines+=("XDG_RUNTIME_DIR=/run/user/${PUID}")
            env_lines+=("XDG_SESSION_TYPE=${sess_type}")
            env_lines+=("QT_QPA_PLATFORM=${qt_plat}")
            env_lines+=("QT_X11_NO_MITSHM=1")
            env_lines+=("GDK_BACKEND=${gdk_back}")
            env_lines+=("ELECTRON_OZONE_PLATFORM_HINT=${electron_hint}")
            env_lines+=("MOZ_ENABLE_WAYLAND=${moz_wayland}")
            env_lines+=("SDL_VIDEODRIVER=${sdl_driver}")
            if [ "${use_xephyr}" -eq 1 ]; then
                env_lines+=("DISPLAY=:99")
            elif [ "${use_x11_unsafe}" -eq 1 ]; then
                env_lines+=("DISPLAY=${DISPLAY}")
                env_lines+=("XAUTHORITY=/tmp/.Xauthority-host")
            fi
            if [ "${use_wayland}" -eq 1 ]; then
                env_lines+=("WAYLAND_DISPLAY=${WAYLAND_DISPLAY}")
            fi
        fi
        if [ "${enable_nvidia}" -eq 1 ]; then
            env_lines+=("NVIDIA_VISIBLE_DEVICES=all")
            env_lines+=("NVIDIA_DRIVER_CAPABILITIES=all")
        fi

        if [ "${#env_lines[@]}" -gt 0 ]; then
            echo "    environment:"
            for el in "${env_lines[@]}"; do
                echo "      - \"${el}\""
            done
        fi
    } > "${RUNTIME_OVERRIDE_FILE}"

    export AGENT_GPU_SUMMARY="iGPU=${enable_igpu}, NVIDIA=${enable_nvidia}"
    export AGENT_GUI_SUMMARY="mode=${display_mode} (Wayland=${use_wayland}, Xephyr-Isolato=${use_xephyr}, X11-Diretto=${use_x11_unsafe})"
    export AGENT_AUDIO_SUMMARY="Audio=${enable_audio}, Microfono=${enable_mic}"
    export AGENT_AUDIO="${enable_audio}"
    export AGENT_MIC="${enable_mic}"
}

start_stack() {
    local target_dir="${1:-${SCRIPT_DIR}/workspace}"
    export HOST_USER="${HOST_USER:-$(id -un)}"
    export HOST_HOME="${HOST_HOME:-$(getent passwd "${HOST_USER}" 2>/dev/null | cut -d: -f6 || echo "${HOME:-/home/${HOST_USER}}")}"
    validate_safe_host_mount "${target_dir}" "WORKSPACE_DIR"

    # Valida immediatamente tutti i volumi extra (CLI -v e AGENT_EXTRA_VOLUMES in .env) prima di qualsiasi build/chiamata Docker
    local _early_env_vols _early_raw_vols _early_item
    _early_env_vols="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_EXTRA_VOLUMES")"
    _early_raw_vols="${AGENT_EXTRA_VOLUMES:-${_early_env_vols}}"
    if [ -n "${_early_raw_vols}" ]; then
        local _early_norm="${_early_raw_vols//;/,}"
        local _early_arr=()
        IFS=',' read -ra _early_arr <<< "${_early_norm}"
        for _early_item in "${_early_arr[@]}"; do
            _early_item="${_early_item#"${_early_item%%[![:space:]]*}"}"
            _early_item="${_early_item%"${_early_item##*[![:space:]]}"}"
            [ -n "${_early_item}" ] && validate_extra_volume_spec "${_early_item}" "AGENT_EXTRA_VOLUMES" >/dev/null
        done
    fi
    if [ "${#CLI_EXTRA_VOLUMES[@]}" -gt 0 ]; then
        local _chk_v
        for _chk_v in "${CLI_EXTRA_VOLUMES[@]}"; do
            [ -n "${_chk_v}" ] && validate_extra_volume_spec "${_chk_v}" "volume extra (-v)" >/dev/null
        done
    fi
    require_docker_ready
    detect_user_and_display
    validate_safe_host_mount "${target_dir}" "WORKSPACE_DIR"
    ensure_images_match_user
    if [ ! -e "${target_dir}" ]; then
        mkdir -p "${target_dir}"
    fi
    export WORKSPACE_DIR="$(realpath "${target_dir}")"
    validate_safe_host_mount "${WORKSPACE_DIR}" "WORKSPACE_DIR"

    # SICUREZZA CRITICA: /workspace è scrivibile dall'agente e può provenire da repo esterni non fidati.
    # NESSUN file dentro /workspace (.agent-box.env) viene MAI letto dall'host per configurare volumi, rete o firewall!
    if [ -f "${WORKSPACE_DIR}/.agent-box.env" ]; then
        echo "[agent-box] ⚠️  SICUREZZA: '${WORKSPACE_DIR}/.agent-box.env' ignorato (la directory /workspace non può modificare permessi, volumi o regole firewall). Usa solo ${SCRIPT_DIR}/.env o i flag CLI." >&2
    fi

    # Carica configurazioni ESCLUSIVAMENTE da fonti fidate sull'host (priorità: CLI > env shell > ./agent-box/.env)
    local host_cpus
    host_cpus="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)"

    local req_cpus="${AGENT_CPUS:-}"
    [ -z "${req_cpus}" ] && req_cpus="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_CPUS")"
    [ -n "${CLI_CPUS}" ] && req_cpus="${CLI_CPUS}"

    if [ -z "${req_cpus}" ] || [ "${req_cpus}" = "all" ] || [ "${req_cpus}" = "ALL" ] || [ "${req_cpus}" = "0" ]; then
        export AGENT_CPUS="${host_cpus}"
    elif awk "BEGIN {exit !(${req_cpus} > ${host_cpus})}" 2>/dev/null; then
        export AGENT_CPUS="${host_cpus}"
    else
        export AGENT_CPUS="${req_cpus}"
    fi

    local mem_limit="${AGENT_MEM_LIMIT:-}"
    [ -z "${mem_limit}" ] && mem_limit="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_MEM_LIMIT")"
    [ -n "${CLI_RAM}" ] && mem_limit="${CLI_RAM}"
    mem_limit="${mem_limit:-8g}"

    # Safety cap RAM: non superare mai (MemAvailable dell'host - 1024 MB) per evitare freeze/OOM dell'host
    local host_avail_kb host_avail_mb safe_max_mb
    host_avail_kb="$(awk '/^MemAvailable:/ {print $2; exit}' /proc/meminfo 2>/dev/null || echo 0)"
    if [ "${host_avail_kb:-0}" -gt 0 ]; then
        host_avail_mb=$((host_avail_kb / 1024))
        safe_max_mb=$((host_avail_mb - 1024))
        [ "${safe_max_mb}" -lt 512 ] && safe_max_mb=512
    else
        safe_max_mb=0
    fi

    local req_mem_lower
    req_mem_lower="$(printf '%s' "${mem_limit}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
    if [ "${req_mem_lower}" = "auto" ] || [ "${req_mem_lower}" = "max" ]; then
        if [ "${safe_max_mb}" -gt 0 ]; then
            mem_limit="${safe_max_mb}m"
        else
            mem_limit="8g"
        fi
    else
        # Supporta anche solo numero intero (es. --ram 12 -> 12g) e normalizza gb/mb/kb per Docker (g/m/k)
        if printf '%s\n' "${req_mem_lower}" | grep -Eq '^[0-9]+$'; then
            req_mem_lower="${req_mem_lower}g"
        fi
        req_mem_lower="${req_mem_lower%b}"
        mem_limit="${req_mem_lower}"
        if [ "${safe_max_mb}" -gt 0 ]; then
            local req_mb=0
            if printf '%s\n' "${req_mem_lower}" | grep -Eq '^[0-9]+(\.[0-9]+)?g(b)?$'; then
                local num="${req_mem_lower%b}"; num="${num%g}"
                req_mb="$(awk -v n="${num}" 'BEGIN {printf "%d", n * 1024}')"
            elif printf '%s\n' "${req_mem_lower}" | grep -Eq '^[0-9]+(\.[0-9]+)?m(b)?$'; then
                local num="${req_mem_lower%b}"; num="${num%m}"
                req_mb="$(awk -v n="${num}" 'BEGIN {printf "%d", n}')"
            elif printf '%s\n' "${req_mem_lower}" | grep -Eq '^[0-9]+k(b)?$'; then
                local num="${req_mem_lower%b}"; num="${num%k}"
                req_mb=$((num / 1024))
            fi
            if [ "${req_mb}" -gt 0 ] && [ "${req_mb}" -gt "${safe_max_mb}" ]; then
                echo "[agent-box] ATTENZIONE: RAM richiesta (${mem_limit}) supera il tetto sicuro disponibile (${safe_max_mb}m = RAM libera host - 1 GB). Limitata automaticamente a ${safe_max_mb}m." >&2
                mem_limit="${safe_max_mb}m"
            fi
        fi
    fi
    export AGENT_MEM_LIMIT="${mem_limit}"

    local shm_size="${AGENT_SHM_SIZE:-}"
    [ -z "${shm_size}" ] && shm_size="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_SHM_SIZE")"
    shm_size="${shm_size:-512m}"
    export AGENT_SHM_SIZE="${shm_size}"

    local gpu_mode="${AGENT_GPU:-}"
    [ -z "${gpu_mode}" ] && gpu_mode="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_GPU")"
    [ -n "${CLI_GPU}" ] && gpu_mode="${CLI_GPU}"
    gpu_mode="${gpu_mode:-auto}"

    local display_mode="${AGENT_DISPLAY_MODE:-}"
    [ -z "${display_mode}" ] && display_mode="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_DISPLAY_MODE")"
    [ -n "${CLI_DISPLAY_MODE}" ] && display_mode="${CLI_DISPLAY_MODE}"
    display_mode="${display_mode:-auto}"

    local screen_size="${AGENT_SCREEN_SIZE:-}"
    [ -z "${screen_size}" ] && screen_size="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_SCREEN_SIZE")"
    [ -n "${CLI_SCREEN_SIZE}" ] && screen_size="${CLI_SCREEN_SIZE}"
    screen_size="${screen_size:-auto}"

    # Se AGENT_SCREEN_SIZE=auto, rileva la risoluzione del monitor principale sull'host
    if [ "${screen_size}" = "auto" ]; then
        local detected_res=""
        if command -v xrandr >/dev/null 2>&1 && [ -n "${DISPLAY:-}" ]; then
            detected_res="$(xrandr --current 2>/dev/null | awk '/ connected primary/{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+x[0-9]+\+/){sub(/\+.*/,"",$i); print $i; exit}}' || true)"
            if [ -z "${detected_res}" ]; then
                detected_res="$(xrandr --current 2>/dev/null | awk '/\*/{print $1; exit}' || true)"
            fi
        fi
        screen_size="${detected_res:-1600x900}"
    fi
    export AGENT_SCREEN_SIZE="${screen_size}"

    local fullscreen_mode="${AGENT_FULLSCREEN:-}"
    [ -z "${fullscreen_mode}" ] && fullscreen_mode="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_FULLSCREEN")"
    [ -n "${CLI_FULLSCREEN}" ] && fullscreen_mode="${CLI_FULLSCREEN}"
    export AGENT_FULLSCREEN="${fullscreen_mode:-0}"

    local audio_mode="${AGENT_AUDIO:-}"
    [ -z "${audio_mode}" ] && audio_mode="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_AUDIO")"
    [ -n "${CLI_AUDIO}" ] && audio_mode="${CLI_AUDIO}"
    audio_mode="${audio_mode:-1}"

    local mic_mode="${AGENT_MIC:-}"
    [ -z "${mic_mode}" ] && mic_mode="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_MIC")"
    [ -n "${CLI_MIC}" ] && mic_mode="${CLI_MIC}"
    mic_mode="${mic_mode:-0}"

    local clip_mode="${AGENT_CLIPBOARD:-}"
    [ -z "${clip_mode}" ] && clip_mode="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_CLIPBOARD")"
    [ -n "${CLI_CLIPBOARD}" ] && clip_mode="${CLI_CLIPBOARD}"
    case "${clip_mode:-1}" in
        0|off|false|no|none) export AGENT_CLIPBOARD=0 ;;
        *)                   export AGENT_CLIPBOARD=1 ;;
    esac

    local show_snitch_win="${OPENSNITCH_SHOW_MAIN_WINDOW:-}"
    [ -z "${show_snitch_win}" ] && show_snitch_win="$(read_env_var "${SCRIPT_DIR}/.env" "OPENSNITCH_SHOW_MAIN_WINDOW")"
    export OPENSNITCH_SHOW_MAIN_WINDOW="${show_snitch_win:-1}"

    local fw_profile="${OPENSNITCH_PROFILE:-}"
    [ -z "${fw_profile}" ] && fw_profile="$(read_env_var "${SCRIPT_DIR}/.env" "OPENSNITCH_PROFILE")"
    [ -n "${CLI_FW_PROFILE}" ] && fw_profile="${CLI_FW_PROFILE}"
    local fw_profile_applied=0
    if [ -n "${fw_profile}" ]; then
        apply_opensnitch_profile "${fw_profile}"
        fw_profile_applied=1
    fi

    # Esporta le impostazioni di rete ESCLUSIVAMENTE da shell host o ./agent-box/.env
    local net_var net_val
    for net_var in AUTO_DNS AUTO_ALLOW_ENV_ENDPOINTS AUTO_ALLOW_OLLAMA OLLAMA_HOST OLLAMA_API_BASE OLLAMA_HOSTS OLLAMA_PORT LOCAL_LLM_BASE_URL OPENAI_BASE_URL; do
        net_val="${!net_var:-}"
        if [ -z "${net_val}" ]; then
            net_val="$(read_env_var "${SCRIPT_DIR}/.env" "${net_var}")"
        fi
        if [ -n "${net_val}" ]; then
            export "${net_var}=${net_val}"
        fi
    done

    # Volumi extra (solo da .env host + CLI -v)
    local raw_vols=""
    local env_vols
    env_vols="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_EXTRA_VOLUMES")"
    raw_vols="${AGENT_EXTRA_VOLUMES:-${env_vols}}"

    local all_extra_vols=()
    if [ -n "${raw_vols}" ]; then
        local normalized_vols="${raw_vols//;/,}"
        IFS=',' read -ra parsed_vols <<< "${normalized_vols}"
        for item in "${parsed_vols[@]}"; do
            item="${item#"${item%%[![:space:]]*}"}"
            item="${item%"${item##*[![:space:]]}"}"
            [ -n "${item}" ] && all_extra_vols+=("${item}")
        done
    fi
    if [ "${#CLI_EXTRA_VOLUMES[@]}" -gt 0 ]; then
        all_extra_vols+=("${CLI_EXTRA_VOLUMES[@]}")
    fi

    # Supporto opzionale per endpoint HTTPS locali con certificato self-signed senza CA in ./certs
    local tls_insecure="${AGENT_TLS_INSECURE:-}"
    [ -z "${tls_insecure}" ] && tls_insecure="$(read_env_var "${SCRIPT_DIR}/.env" "AGENT_TLS_INSECURE")"
    if [ "${tls_insecure}" = "1" ]; then
        echo "[agent-box] ⚠️  ATTENZIONE SICUREZZA: AGENT_TLS_INSECURE=1 disabilita la verifica dei certificati TLS in Node.js! Consigliato copiare la CA in ./certs e impostare AGENT_TLS_INSECURE=0." >&2
        export NODE_TLS_REJECT_UNAUTHORIZED=0
    fi

    generate_runtime_override "${gpu_mode}" "${display_mode}" "${shm_size}" "${audio_mode}" "${mic_mode}" "${all_extra_vols[@]}"

    echo "[agent-box] Utente rilevato : ${HOST_USER} (UID=${PUID}, GID=${PGID})"
    echo "[agent-box] Sessione grafica: ${XDG_SESSION_TYPE} | Agente GUI: ${AGENT_GUI_SUMMARY}"
    echo "[agent-box] Risorse CPU/RAM : ${AGENT_CPUS}/${host_cpus} core | RAM=${AGENT_MEM_LIMIT}$([ "${safe_max_mb}" -gt 0 ] && printf ' (max sicuro=%sm)' "${safe_max_mb}") | ${AGENT_GPU_SUMMARY} | ${AGENT_AUDIO_SUMMARY}"
    echo "[agent-box] Workspace       : ${WORKSPACE_DIR}"
    if [ "${#all_extra_vols[@]}" -gt 0 ]; then
        echo "[agent-box] Volumi extra    : ${all_extra_vols[*]}"
    fi

    local fw_was_running=0
    if [ "$(docker inspect -f '{{.State.Status}}' agent-box-firewall 2>/dev/null || true)" = "running" ]; then
        fw_was_running=1
    fi

    dc up -d opensnitch-ui firewall agent

    # Se è stato appena applicato un profilo firewall mentre il container era già attivo,
    # riavvia firewall così entrypoint.sh rigenera subito le regole prioritarie da .env (010..013-*)
    if [ "${fw_profile_applied}" -eq 1 ] && [ "${fw_was_running}" -eq 1 ]; then
        dc restart firewall >/dev/null
    fi

    # Verifica rapida che i container critici non siano andati subito in crash
    sleep 1
    local fw_state
    fw_state="$(docker inspect -f '{{.State.Status}}' agent-box-firewall 2>/dev/null || echo "missing")"
    if [ "${fw_state}" != "running" ]; then
        echo "[agent-box] ERRORE: il container 'firewall' non è in esecuzione (stato: ${fw_state}). Log:"
        dc logs --tail=30 firewall
        exit 1
    fi

    # Pulisce eventuali trigger IPC residui prima dell'avvio
    rm -f "${RUNTIME_DIR}/ipc/toggle-fullscreen" "${RUNTIME_DIR}/ipc/start-xephyr" 2>/dev/null || true

    # Assicura che host.docker.internal risolva sempre verso il gateway ATTUALE di agent-box_agent_net in ./hosts
    # (aggiorna anche un eventuale vecchio IP se Docker ha cambiato subnet bridge dopo un riavvio)
    local gw_ip
    gw_ip="$(docker network inspect -f '{{range .IPAM.Config}}{{.Gateway}}{{end}}' agent-box_agent_net 2>/dev/null || true)"
    if printf '%s\n' "${gw_ip}" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; then
        if grep -qE '[[:space:]]host\.docker\.internal([[:space:]]|$)' "${SCRIPT_DIR}/hosts" 2>/dev/null; then
            if ! grep -qE "^${gw_ip//./\\.}[[:space:]]+host\.docker\.internal([[:space:]]|$)" "${SCRIPT_DIR}/hosts" 2>/dev/null; then
                awk -v gw="${gw_ip}" '
                    /[[:space:]]host\.docker\.internal([[:space:]]|$)/ { print gw " host.docker.internal"; next }
                    { print }
                ' "${SCRIPT_DIR}/hosts" > "${SCRIPT_DIR}/hosts.tmp" && mv -f "${SCRIPT_DIR}/hosts.tmp" "${SCRIPT_DIR}/hosts"
                # Riavvia firewall se l IP gateway è cambiato così la regola 010-allow-env-ollama punta al nuovo gateway
                dc restart firewall >/dev/null 2>&1 || true
            fi
        else
            echo "${gw_ip} host.docker.internal" >> "${SCRIPT_DIR}/hosts"
        fi
    fi
}

# ==============================================================================
# 3. SCANNER ANTI-PERSISTENZA POST-SESSIONE SU /WORKSPACE
#    Rileva modifiche a .git/config, .git/hooks/*, .envrc, .vscode/tasks.json,
#    .gdbinit/.lldbinit che potrebbero eseguire codice sull'host fuori dalla sandbox!
# ==============================================================================
WORKSPACE_TRAP_SNAPSHOT=""

collect_workspace_trap_hashes() {
    local ws="$1"
    [ -d "${ws}" ] || return 0
    local cand
    for cand in \
        "${ws}/.git/config" \
        "${ws}/.envrc" \
        "${ws}/.vscode/tasks.json" \
        "${ws}/.vscode/settings.json" \
        "${ws}/.gdbinit" \
        "${ws}/.lldbinit"; do
        if [ -f "${cand}" ] || [ -L "${cand}" ]; then
            sha256sum "${cand}" 2>/dev/null || printf 'LINK %s -> %s\n' "${cand}" "$(readlink "${cand}" 2>/dev/null || true)"
        fi
    done
    if [ -d "${ws}/.git/hooks" ]; then
        while IFS= read -r -d '' hook; do
            case "${hook}" in
                *.sample) continue ;;
            esac
            sha256sum "${hook}" 2>/dev/null || printf 'LINK %s -> %s\n' "${hook}" "$(readlink "${hook}" 2>/dev/null || true)"
        done < <(find "${ws}/.git/hooks" -maxdepth 1 \( -type f -o -type l \) -print0 2>/dev/null | sort -z)
    fi
}

arm_workspace_trap_guard() {
    local ws="${WORKSPACE_DIR:-}"
    [ -d "${ws}" ] || return 0
    WORKSPACE_TRAP_SNAPSHOT="$(mktemp "${RUNTIME_DIR}/ws-guard.XXXXXX" 2>/dev/null || mktemp)"
    chmod 0600 "${WORKSPACE_TRAP_SNAPSHOT}" 2>/dev/null || true
    collect_workspace_trap_hashes "${ws}" > "${WORKSPACE_TRAP_SNAPSHOT}"
    trap 'verify_workspace_traps' EXIT
}

verify_workspace_traps() {
    local snap="${WORKSPACE_TRAP_SNAPSHOT:-}"
    WORKSPACE_TRAP_SNAPSHOT=""
    [ -n "${snap}" ] && [ -f "${snap}" ] || return 0
    local ws="${WORKSPACE_DIR:-}"
    local after_file
    after_file="$(mktemp "${RUNTIME_DIR}/ws-guard-after.XXXXXX" 2>/dev/null || mktemp)"
    collect_workspace_trap_hashes "${ws}" > "${after_file}"

    if ! cmp -s "${snap}" "${after_file}"; then
        echo "" >&2
        echo "==================================================================" >&2
        echo " 🚨 AVVISO SICUREZZA POST-SESSIONE (Controllo Anti-Persistenza Host)" >&2
        echo "==================================================================" >&2
        echo " Durante la sessione nella sandbox sono stati creati o modificati" >&2
        echo " file di configurazione/hook in '${ws}' che potrebbero eseguire" >&2
        echo " comandi sull'HOST fuori da Docker (es. lanciando git, cd o l'IDE):" >&2
        diff -u "${snap}" "${after_file}" | grep -E '^[+-][0-9a-fA-F]{64}|^[+-]LINK ' | sed 's/^/   /' >&2 || true
        if [ -f "${ws}/.git/config" ] && grep -iEq '^[[:space:]]*(fsmonitor|sshCommand|hooksPath|gitProxy|askPass|pager|editor|textconv|external|smudge|clean|process)[[:space:]]*=|^[[:space:]]*[a-zA-Z0-9_-]+[[:space:]]*=[[:space:]]*!' "${ws}/.git/config" 2>/dev/null; then
            echo "" >&2
            echo " ⚠️  ATTENZIONE CRITICA: trovate direttive eseguibili in ${ws}/.git/config:" >&2
            grep -inE '^[[:space:]]*(fsmonitor|sshCommand|hooksPath|gitProxy|askPass|pager|editor|textconv|external|smudge|clean|process)[[:space:]]*=|^[[:space:]]*[a-zA-Z0-9_-]+[[:space:]]*=[[:space:]]*!' "${ws}/.git/config" | sed 's/^/      /' >&2 || true
        fi
        echo " 👉 Controlla questi file con 'cat' o 'less' PRIMA di eseguire" >&2
        echo "    comandi git, direnv o aprire l'IDE direttamente sull'host!" >&2
        echo "==================================================================" >&2
    fi
    rm -f "${snap}" "${after_file}" 2>/dev/null || true
    # Rimuovi anche eventuali bit SUID/SGID eventualmente scritti in ./agent-home durante la sessione
    find "${SCRIPT_DIR}/agent-home" -perm /6000 -type f -exec chmod a-s {} + 2>/dev/null || true
}

run_test_popup() {
    start_stack "${SCRIPT_DIR}/workspace"
    echo ""
    echo "=================================================================="
    echo " 🔔 TEST POPUP OPENSNITCH SU WAYLAND / XWAYLAND"
    echo "=================================================================="
    echo "1. Verifica socket tra opensnitch-ui e opensnitchd:"
    if [ -S "${SCRIPT_DIR}/opensnitch/socket/osui.sock" ]; then
        ls -la "${SCRIPT_DIR}/opensnitch/socket/osui.sock"
        echo "   [OK] Socket osui.sock attivo!"
    else
        echo "   [ERRORE] Socket osui.sock non trovato. Log di opensnitch-ui:"
        dc logs --tail=30 opensnitch-ui
        exit 1
    fi
    echo ""
    echo "2. Invio richiesta HTTP di test dall'agente verso https://example.com ..."
    echo "   👉 Dovresti vedere apparire ora il popup di OpenSnitch sul desktop!"
    dc exec agent curl -I -sS --max-time 25 https://example.com || echo "   [Connessione bloccata o rifiutata da OpenSnitch]"
    echo "=================================================================="
}

run_security_audit() {
    start_stack "${SCRIPT_DIR}/workspace"
    echo ""
    echo "=================================================================="
    echo " 🔍 AUDIT DI SICUREZZA E ISOLAMENTO (Eseguito dentro 'agent')"
    echo "=================================================================="
    dc exec agent bash -c '
        echo "1. Utente corrente (non-root):"
        id
        echo ""
        echo "2. Capabilities del kernel (devono essere tutte 0000000000000000):"
        grep -E "^(CapInh|CapPrm|CapEff|CapBnd|CapAmb|NoNewPrivs):" /proc/self/status
        echo ""
        echo "3. Verifica Root Filesystem in sola lettura (read_only: true):"
        if touch /test_ro 2>/dev/null; then
            echo "   [FAIL] Root filesystem scrivibile!"
            rm -f /test_ro
        else
            echo "   [OK] Scrittura su / bloccata (Read-only file system)"
        fi
        echo ""
        echo "4. Verifica isolamento socket OpenSnitch UI (/run/opensnitch/osui.sock):"
        if [ -e /run/opensnitch/osui.sock ]; then
            echo "   [FAIL] Socket OpenSnitch visibile dall agente!"
        else
            echo "   [OK] Socket OpenSnitch invisibile all agente (nessuna auto-approvazione possibile)"
        fi
        echo ""
        echo "5. Tentativo di uccidere o leggere /proc/environ di opensnitchd dall agente (deve fallire con EPERM/EACCES):"
        SNITCH_PID=$(pgrep -x opensnitchd || true)
        if [ -n "$SNITCH_PID" ]; then
            if kill -9 "$SNITCH_PID" 2>/dev/null; then
                echo "   [FAIL] L agente è riuscito a terminare opensnitchd!"
            else
                echo "   [OK] kill -9 su opensnitchd (PID $SNITCH_PID) bloccato dal kernel (EPERM)"
            fi
            if cat "/proc/$SNITCH_PID/environ" >/dev/null 2>&1; then
                echo "   [FAIL] L agente riesce a leggere /proc/$SNITCH_PID/environ!"
            else
                echo "   [OK] Lettura /proc/$SNITCH_PID/environ bloccata dal kernel (Permission denied)"
            fi
        else
            echo "   [INFO] PID namespace isolato o opensnitchd non visibile"
        fi
        echo ""
        echo "6. Verifica noexec su /tmp e invisibilità socket Docker / microfono:"
        cp /bin/true /tmp/test_exec_bin 2>/dev/null || true
        if /tmp/test_exec_bin 2>/dev/null; then
            echo "   [FAIL] /tmp permette esecuzione di binari!"
        else
            echo "   [OK] Esecuzione binari in /tmp bloccata (noexec)"
        fi
        rm -f /tmp/test_exec_bin 2>/dev/null || true
        if [ -e /var/run/docker.sock ] || [ -e /run/docker.sock ]; then
            echo "   [FAIL] Socket Docker esposto dentro l agente!"
        else
            echo "   [OK] Socket Docker assente (nessun container escape via Docker daemon)"
        fi
        if [ "${AGENT_MIC:-0}" = "0" ]; then
            if [ -e /run/agent-audio/capture.fifo ]; then
                echo "   [FAIL] capture.fifo presente nonostante AGENT_MIC=0!"
            else
                echo "   [OK] Microfono fisicamente assente dal container (capture.fifo non montato)"
            fi
        fi
        if rm -f /run/agent-audio/playback.fifo 2>/dev/null; then
            echo "   [FAIL] playback.fifo rimovibile/sostituibile con symlink!"
        else
            echo "   [OK] playback.fifo protetto da rimozione/symlink replacement"
        fi
        echo ""
        echo "7. Verifica integrità startup shell (~/.bashrc / ~/.profile) e assenza binari SUID/SGID:"
        if grep -E "LD_PRELOAD|LD_AUDIT" "$HOME/.bashrc" "$HOME/.profile" "$HOME/.bash_profile" 2>/dev/null; then
            echo "   [WARN] Trovato LD_PRELOAD/LD_AUDIT nei file di avvio di $HOME!"
        else
            echo "   [OK] Nessun hook LD_PRELOAD/LD_AUDIT nei file di avvio della home agente"
        fi
        SUID_FOUND="$(find / -xdev -perm /6000 -type f 2>/dev/null | head -n 5 || true)"
        if [ -n "$SUID_FOUND" ]; then
            echo "   [INFO] Binari SUID nel rootfs (neutralizzati da no-new-privileges=1 e CapBnd=0)"
        else
            echo "   [OK] Zero binari SUID/SGID presenti nell immagine container"
        fi
        if touch /etc/hosts 2>/dev/null; then
            echo "   [FAIL] /etc/hosts scrivibile dall agente!"
        else
            echo "   [OK] /etc/hosts montato in sola lettura (impossibile avvelenare la risoluzione nomi)"
        fi
    '
    echo "=================================================================="
}

# Parsing opzioni globali prima del sottocomando
while [ $# -gt 0 ]; do
    case "$1" in
        -v|--volume)
            if [ $# -lt 2 ]; then
                echo "[agent-box] ERRORE: $1 richiede un argomento (host:container[:ro|rw])." >&2
                exit 1
            fi
            CLI_EXTRA_VOLUMES+=("$2")
            shift 2
            ;;
        --volume=*)
            CLI_EXTRA_VOLUMES+=("${1#*=}")
            shift
            ;;
        --cpus)
            if [ $# -lt 2 ]; then
                echo "[agent-box] ERRORE: --cpus richiede un argomento." >&2
                exit 1
            fi
            CLI_CPUS="$2"
            shift 2
            ;;
        --cpus=*)
            CLI_CPUS="${1#*=}"
            shift
            ;;
        --ram|--mem|--memory)
            if [ $# -lt 2 ]; then
                echo "[agent-box] ERRORE: $1 richiede un argomento (es. 4g, 16g, 6144m, auto)." >&2
                exit 1
            fi
            CLI_RAM="$2"
            shift 2
            ;;
        --ram=*|--mem=*|--memory=*)
            CLI_RAM="${1#*=}"
            shift
            ;;
        --gpu)
            if [ $# -lt 2 ]; then
                echo "[agent-box] ERRORE: --gpu richiede un argomento (auto|all|igpu|nvidia|none)." >&2
                exit 1
            fi
            CLI_GPU="$2"
            shift 2
            ;;
        --gpu=*)
            CLI_GPU="${1#*=}"
            shift
            ;;
        --display)
            if [ $# -lt 2 ]; then
                echo "[agent-box] ERRORE: --display richiede un argomento (auto|wayland|xwayland|x11|none)." >&2
                exit 1
            fi
            CLI_DISPLAY_MODE="$2"
            shift 2
            ;;
        --display=*)
            CLI_DISPLAY_MODE="${1#*=}"
            shift
            ;;
        --screen)
            if [ $# -lt 2 ]; then
                echo "[agent-box] ERRORE: --screen richiede una risoluzione (es. 1920x1080)." >&2
                exit 1
            fi
            CLI_SCREEN_SIZE="$2"
            shift 2
            ;;
        --screen=*)
            CLI_SCREEN_SIZE="${1#*=}"
            shift
            ;;
        --fullscreen)
            CLI_FULLSCREEN="1"
            shift
            ;;
        --no-gui)
            CLI_DISPLAY_MODE="none"
            shift
            ;;
        --audio)
            if [ $# -lt 2 ]; then
                echo "[agent-box] ERRORE: --audio richiede un argomento (on|off|1|0)." >&2
                exit 1
            fi
            CLI_AUDIO="$2"
            shift 2
            ;;
        --audio=*)
            CLI_AUDIO="${1#*=}"
            shift
            ;;
        --no-audio)
            CLI_AUDIO="0"
            CLI_MIC="0"
            shift
            ;;
        --mic)
            if [ $# -ge 2 ] && [[ "$2" =~ ^(on|off|1|0|true|false|yes|no)$ ]]; then
                CLI_MIC="$2"
                shift 2
            else
                CLI_MIC="1"
                shift
            fi
            ;;
        --mic=*)
            CLI_MIC="${1#*=}"
            shift
            ;;
        --no-mic)
            CLI_MIC="0"
            shift
            ;;
        --clipboard)
            if [ $# -ge 2 ] && [[ "$2" =~ ^(on|off|1|0|true|false|yes|no)$ ]]; then
                CLI_CLIPBOARD="$2"
                shift 2
            else
                CLI_CLIPBOARD="1"
                shift
            fi
            ;;
        --clipboard=*)
            CLI_CLIPBOARD="${1#*=}"
            shift
            ;;
        --no-clipboard)
            CLI_CLIPBOARD="0"
            shift
            ;;
        --fw-profile)
            if [ $# -lt 2 ]; then
                echo "[agent-box] ERRORE: --fw-profile richiede un argomento." >&2
                exit 1
            fi
            CLI_FW_PROFILE="$2"
            shift 2
            ;;
        --fw-profile=*)
            CLI_FW_PROFILE="${1#*=}"
            shift
            ;;
        -h|--help)
            print_usage
            exit 0
            ;;
        --)
            shift
            break
            ;;
        -*)
            echo "[agent-box] ERRORE: opzione sconosciuta '$1'." >&2
            print_usage
            exit 1
            ;;
        *)
            break
            ;;
    esac
done

run_agent_cmd() {
    local agent_bin="$1"
    shift
    local target="${SCRIPT_DIR}/workspace"
    if [ -d "${1:-}" ]; then
        target="$1"
        shift
    fi
    start_stack "${target}"
    arm_workspace_trap_guard
    dc exec agent bash -c '"$1" "${@:2}"; status=$?; echo ""; echo "[agent-box] Sessione $1 terminata (exit $status). Sei nella shell del container (digita exit per uscire)."; exec bash' _ "${agent_bin}" "$@"
}

CMD="${1:-shell}"
shift || true

case "${CMD}" in
    check-deps|doctor|deps)
        check_host_dependencies
        ;;
    pull)
        require_docker_ready
        detect_user_and_display
        local_prefix="${1:-${AGENT_BOX_IMAGE_PREFIX:-ghcr.io/vetto-91/}}"
        local_tag="${2:-${AGENT_BOX_IMAGE_TAG:-latest}}"
        case "${local_prefix}" in
            */) ;;
            *) local_prefix="${local_prefix}/" ;;
        esac
        echo "[agent-box] Scaricamento immagini precompilate da ${local_prefix}agent-box-*:${local_tag} ..."
        for svc in ui firewall agent; do
            remote_img="${local_prefix}agent-box-${svc}:${local_tag}"
            echo "[agent-box] docker pull ${remote_img}"
            docker pull "${remote_img}"
            docker tag "${remote_img}" "agent-box-${svc}:local"
        done
        # Se l'utente locale ha UID o GID != 1000 (es. 1001), adatta istantaneamente le immagini scaricate senza ricompilare da zero
        remote_ui_img="${local_prefix}agent-box-ui:${local_tag}"
        pulled_ui_uid="$(docker inspect -f '{{index .Config.Labels "agentbox.uid"}}' "${remote_ui_img}" 2>/dev/null || true)"
        pulled_ui_gid="$(docker inspect -f '{{index .Config.Labels "agentbox.gid"}}' "${remote_ui_img}" 2>/dev/null || true)"
        if [ "${pulled_ui_uid}" != "${PUID}" ] || [ "${pulled_ui_gid}" != "${PGID}" ]; then
            echo "[agent-box] Adattamento rapido agent-box-ui:local per UID=${PUID}, GID=${PGID}..."
            docker build --no-cache -t agent-box-ui:local - <<EOF
FROM ${remote_ui_img}
USER 0:0
RUN set -eu; \
    touch /etc/passwd /etc/group /etc/shadow /etc/gshadow; \
    if grep -q '^snitch:' /etc/group; then \
        awk -F: -v OFS=: -v g='${PGID}' '\$1 == "snitch" { \$3 = g } { print }' /etc/group > /etc/group.new && cat /etc/group.new > /etc/group && rm -f /etc/group.new; \
    else \
        groupadd -g '${PGID}' -o snitch; \
    fi; \
    if grep -q '^snitch:' /etc/passwd; then \
        awk -F: -v OFS=: -v u='${PUID}' -v g='${PGID}' '\$1 == "snitch" { \$3 = u; \$4 = g } { print }' /etc/passwd > /etc/passwd.new && cat /etc/passwd.new > /etc/passwd && rm -f /etc/passwd.new; \
    else \
        useradd -m -u '${PUID}' -g '${PGID}' -o -s /bin/sh snitch; \
    fi; \
    mkdir -p /run/opensnitch /home/snitch/.config/opensnitch; \
    chown -R '${PUID}:${PGID}' /run/opensnitch /home/snitch; \
    test "\$(id -u snitch)" = '${PUID}' && test "\$(id -g snitch)" = '${PGID}'
LABEL agentbox.uid="${PUID}" agentbox.gid="${PGID}"
USER ${PUID}:${PGID}
EOF
        fi

        remote_agent_img="${local_prefix}agent-box-agent:${local_tag}"
        pulled_agent_uid="$(docker inspect -f '{{index .Config.Labels "agentbox.uid"}}' "${remote_agent_img}" 2>/dev/null || true)"
        pulled_agent_gid="$(docker inspect -f '{{index .Config.Labels "agentbox.gid"}}' "${remote_agent_img}" 2>/dev/null || true)"
        if [ "${pulled_agent_uid}" != "${PUID}" ] || [ "${pulled_agent_gid}" != "${PGID}" ]; then
            echo "[agent-box] Adattamento rapido agent-box-agent:local per UID=${PUID}, GID=${PGID}..."
            docker build --no-cache -t agent-box-agent:local - <<EOF
FROM ${remote_agent_img}
USER 0:0
RUN set -eu; \
    touch /etc/passwd /etc/group /etc/shadow /etc/gshadow; \
    if grep -q '^agent:' /etc/group; then \
        awk -F: -v OFS=: -v g='${PGID}' '\$1 == "agent" { \$3 = g } { print }' /etc/group > /etc/group.new && cat /etc/group.new > /etc/group && rm -f /etc/group.new; \
    else \
        groupadd -g '${PGID}' -o agent; \
    fi; \
    if grep -q '^agent:' /etc/passwd; then \
        awk -F: -v OFS=: -v u='${PUID}' -v g='${PGID}' '\$1 == "agent" { \$3 = u; \$4 = g } { print }' /etc/passwd > /etc/passwd.new && cat /etc/passwd.new > /etc/passwd && rm -f /etc/passwd.new; \
    else \
        useradd -m -u '${PUID}' -g '${PGID}' -o -s /bin/bash agent; \
    fi; \
    mkdir -p /workspace /home/agent/.npm-global /home/agent/.local/bin /home/agent/.cache; \
    chown -R '${PUID}:${PGID}' /workspace /home/agent; \
    test "\$(id -u agent)" = '${PUID}' && test "\$(id -g agent)" = '${PGID}'
LABEL agentbox.uid="${PUID}" agentbox.gid="${PGID}"
USER ${PUID}:${PGID}
EOF
        fi
        echo "[agent-box] Immagini pronte e taggate come agent-box-{ui,firewall,agent}:local (UID=${PUID}, GID=${PGID})!"
        ;;
    build)
        require_docker_ready
        detect_user_and_display
        echo "[agent-box] Build immagini per ${HOST_USER} (UID=${PUID}, GID=${PGID})..."
        docker compose -f "${SCRIPT_DIR}/docker-compose.yml" build \
            --build-arg PUID="${PUID}" \
            --build-arg PGID="${PGID}" \
            "$@"
        ;;
    shell|sh|bash)
        TARGET="${1:-${SCRIPT_DIR}/workspace}"
        start_stack "${TARGET}"
        arm_workspace_trap_guard
        dc exec agent bash
        ;;
    claude|grok|agy|pi|gemini|opencode|aider|hermes|vibe|\
    claude-desktop|claude-gui|\
    chatgpt-desktop|chatgpt-gui|codex-desktop|codex-gui|\
    opencode-desktop|opencode-gui|opencode-web|\
    aider-desktop|aider-gui|\
    grok-desktop|grok-gui|\
    gemini-desktop|gemini-gui|\
    agy-desktop|agy-gui|antigravity-desktop|antigravity-gui|\
    pi-desktop|pi-gui|\
    hermes-desktop|hermes-gui|\
    vibe-desktop|vibe-gui|mistral-desktop|mistral-gui|\
    firefox-desktop|firefox-gui|browser)
        run_agent_cmd "${CMD}" "$@"
        ;;
    firefox)
        run_agent_cmd agent-browser "$@"
        ;;
    mistral)
        run_agent_cmd vibe "$@"
        ;;
    chatgpt|codex)
        run_agent_cmd codex "$@"
        ;;
    exec)
        if [ -d "${1:-}" ]; then
            TARGET="$1"
            shift
        else
            TARGET="${SCRIPT_DIR}/workspace"
        fi
        start_stack "${TARGET}"
        arm_workspace_trap_guard
        dc exec agent "$@"
        ;;
    apt|apt-get)
        start_stack "${SCRIPT_DIR}/workspace"
        dc exec agent agent-apt "$@"
        ;;
    fullscreen)
        mkdir -p "${RUNTIME_DIR}/ipc"
        rm -f "${RUNTIME_DIR}/ipc/toggle-fullscreen"
        touch "${RUNTIME_DIR}/ipc/toggle-fullscreen"
        echo "[agent-box] Toggle schermo intero inviato a Agent-Box Virtual Monitor (:99)."
        ;;
    test-popup|popup)
        run_test_popup
        ;;
    test-isolation|audit)
        run_security_audit
        ;;
    fw-profile|rules)
        if [ -z "${1:-}" ] || [ "${1:-}" = "list" ]; then
            echo "Profili regole OpenSnitch disponibili in ./opensnitch-profiles (e in /home/snitch/opensnitch-profiles nella GUI):"
            for pdir in "${SCRIPT_DIR}/opensnitch-profiles"/*; do
                [ -d "${pdir}" ] && echo "  - $(basename "${pdir}") ($(ls -1 "${pdir}"/*.json 2>/dev/null | wc -l) regole)"
            done
            echo ""
            echo "Regole attualmente presenti in ./opensnitch/rules:"
            ls -1 "${SCRIPT_DIR}/opensnitch/rules"/*.json 2>/dev/null | xargs -r -n1 basename || echo "  (nessuna)"
        else
            apply_opensnitch_profile "$1"
            if [ "$(docker inspect -f '{{.State.Status}}' agent-box-firewall 2>/dev/null || true)" = "running" ]; then
                echo "[agent-box] Riavvio container firewall per applicare immediatamente le nuove regole..."
                dc restart firewall
            fi
        fi
        ;;
    stop|down)
        detect_user_and_display
        dc down
        rm -f "${RUNTIME_DIR}/ipc/toggle-fullscreen" "${RUNTIME_DIR}/ipc/start-xephyr" "${RUNTIME_OVERRIDE_FILE}" 2>/dev/null || true
        ;;
    logs)
        detect_user_and_display
        dc logs -f "$@"
        ;;
    *)
        print_usage
        exit 1
        ;;
esac
