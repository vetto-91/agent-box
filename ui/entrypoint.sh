#!/bin/sh
set -eu

# umask 0077 garantisce che il socket Unix /run/opensnitch/osui.sock sia accessibile
# solo all'utente PUID (opensnitch-ui) e a root/DAC_OVERRIDE (opensnitchd nel firewall)
umask 0077

CONFIG_DIR="/home/snitch/.config/opensnitch"
CONFIG_FILE="${CONFIG_DIR}/settings.conf"
SOCKET_PATH="/run/opensnitch/osui.sock"

mkdir -p "${CONFIG_DIR}"
rm -f "${SOCKET_PATH}" /tmp/osui.sock
ln -sf "${SOCKET_PATH}" /tmp/osui.sock

# Pre-configura (o aggiorna in modo non distruttivo) opensnitch-ui sul socket condiviso col firewall
# Sicurezza Fail-Closed:
# - default_action = 0 (ACTION_DENY_IDX -> DENY automatico allo scadere del timeout di 30s!)
# - default_duration = 0 (once)
# - default_target = 3 (destinazione esatta, mai intero eseguibile o intera porta)
# - default_popup_advanced_dstport = true (vincola anche la porta di destinazione)
# - disable_popups = false
/usr/bin/python3 - "${SOCKET_PATH}" <<'PY'
import sys
from PyQt5 import QtCore

sock = f"unix://{sys.argv[1]}"
s = QtCore.QSettings("opensnitch", "settings")
s.setValue("global/server_address", sock)
s.setValue("global/address", sock)
if s.value("global/default_timeout") is None:
    s.setValue("global/default_timeout", 30)
s.setValue("global/default_action", 0)
s.setValue("global/default_duration", 0)
s.setValue("global/default_target", 3)
s.setValue("global/default_popup_advanced_dstport", True)
s.setValue("global/disable_popups", False)
s.sync()
PY

# Rende il cookie Xauthority indipendente dall'hostname del container (FamilyWild)
if [ -n "${XAUTHORITY:-}" ] && [ -s "${XAUTHORITY}" ] && command -v xauth >/dev/null 2>&1; then
    XAUTH_TMP="/tmp/.Xauthority"
    rm -f "${XAUTH_TMP}"
    xauth -f "${XAUTHORITY}" nlist 2>/dev/null | sed -e 's/^..../ffff/' | xauth -f "${XAUTH_TMP}" nmerge - >/dev/null 2>&1 || cp -f "${XAUTHORITY}" "${XAUTH_TMP}" 2>/dev/null || true
    if [ -s "${XAUTH_TMP}" ]; then
        export XAUTHORITY="${XAUTH_TMP}"
    fi
fi

# Rilevamento automatico Wayland vs XWayland/X11 dentro il container
if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/${WAYLAND_DISPLAY}" ]; then
    echo "[opensnitch-ui] Socket Wayland rilevato: ${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}"
    export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-wayland;xcb}"
elif [ -z "${QT_QPA_PLATFORM:-}" ] || [ "${QT_QPA_PLATFORM}" = "wayland;xcb" ]; then
    echo "[opensnitch-ui] Socket Wayland non trovato in ${XDG_RUNTIME_DIR:-}/${WAYLAND_DISPLAY:-}, uso X11/XWayland (xcb) su DISPLAY=${DISPLAY:-:0}"
    export QT_QPA_PLATFORM="xcb"
fi

export QT_X11_NO_MITSHM=1
export QT_XCB_GL_INTEGRATION="${QT_XCB_GL_INTEGRATION:-none}"
export LIBGL_ALWAYS_SOFTWARE="${LIBGL_ALWAYS_SOFTWARE:-1}"

echo "[opensnitch-ui] Utente: $(id)"
echo "[opensnitch-ui] QT_QPA_PLATFORM=${QT_QPA_PLATFORM}"
echo "[opensnitch-ui] Finestra principale all'avvio: ${OPENSNITCH_SHOW_MAIN_WINDOW:-1}"

# Bridge audio tramite FIFO PCM unidirezionali (il socket PulseAudio dell'host non viene MAI esposto ad agent)
# Nota di sicurezza: AGENT_MIC viene passato dall'host a opensnitch-ui, quindi l'agente non può auto-abilitare il microfono
if [ "${AGENT_AUDIO:-1}" = "1" ] && [ -d /run/agent-audio ] && command -v pacat >/dev/null 2>&1; then
    # Disabilita SHM tra container e host (evita audio muto tra IPC namespace diversi su PipeWire/PulseAudio)
    cat <<'EOF' > /tmp/pulse-client.conf
enable-shm = no
autospawn = no
EOF
    (
        unset DBUS_SESSION_BUS_ADDRESS
        HOST_PULSE_SOCK="/run/user/$(id -u)/pulse/native"
        export PULSE_SERVER="unix:${HOST_PULSE_SOCK}"
        export PULSE_CLIENTCONFIG="/tmp/pulse-client.conf"
        export XDG_CONFIG_HOME="/tmp"
        if [ -r /tmp/.pulse-cookie ]; then
            export PULSE_COOKIE="/tmp/.pulse-cookie"
        fi
        while true; do
            if [ -p /run/agent-audio/playback.fifo ] && [ -S "${HOST_PULSE_SOCK}" ]; then
                echo "[opensnitch-ui] Audio bridge playback attivo -> ${HOST_PULSE_SOCK}"
                pacat --playback --raw --format=s16le --rate=48000 --channels=2 --latency-msec=40 \
                    --property=application.name=agent-box < /run/agent-audio/playback.fifo || true
                sleep 1
            else
                sleep 1
            fi
        done
    ) &
    if [ "${AGENT_MIC:-0}" = "1" ]; then
        (
            unset DBUS_SESSION_BUS_ADDRESS
            HOST_PULSE_SOCK="/run/user/$(id -u)/pulse/native"
            export PULSE_SERVER="unix:${HOST_PULSE_SOCK}"
            export PULSE_CLIENTCONFIG="/tmp/pulse-client.conf"
            export XDG_CONFIG_HOME="/tmp"
            if [ -r /tmp/.pulse-cookie ]; then
                export PULSE_COOKIE="/tmp/.pulse-cookie"
            fi
            while true; do
                if [ -p /run/agent-audio/capture.fifo ] && [ -S "${HOST_PULSE_SOCK}" ]; then
                    echo "[opensnitch-ui] Audio bridge microfono attivo <- ${HOST_PULSE_SOCK}"
                    pacat --record --raw --format=s16le --rate=48000 --channels=1 --latency-msec=40 \
                        --property=application.name=agent-box-mic > /run/agent-audio/capture.fifo || true
                    sleep 1
                else
                    sleep 1
                fi
            done
        ) &
    fi
fi

# Server X11 annidato e isolato (Xephyr :99) avvolto in QMainWindow (xephyr-host.py):
# - Conferma alla chiusura ("Sì, chiudi" / "Annulla") per evitare la chiusura accidentale delle app grafiche
# - Toggle schermo intero (F11 / ./agent-box.sh fullscreen) e ridimensionamento dinamico RandR
# - Impedisce agli agenti di fare screenshot degli schermi host, keylogging o cliccare sui popup OpenSnitch
if [ "${AGENT_XEPHYR_ENABLED:-0}" = "1" ] && command -v Xephyr >/dev/null 2>&1; then
    XEPHYR_DISPLAY="${AGENT_XEPHYR_DISPLAY:-:99}"
    XEPHYR_SCREEN="${AGENT_SCREEN_SIZE:-1600x900}"
    XEPHYR_FS="${AGENT_FULLSCREEN:-0}"
    echo "[opensnitch-ui] Avvio monitor virtuale isolato Xephyr ${XEPHYR_DISPLAY} (${XEPHYR_SCREEN}, fullscreen=${XEPHYR_FS})..."
    rm -f "/tmp/.X11-unix/X${XEPHYR_DISPLAY#:}" "/tmp/.X${XEPHYR_DISPLAY#:}-lock" /run/agent-ipc/toggle-fullscreen /run/agent-ipc/start-xephyr 2>/dev/null || true
    if [ -x /usr/local/bin/xephyr-host.py ]; then
        (
            unset DBUS_SESSION_BUS_ADDRESS
            umask 0022
            export QT_QPA_PLATFORM=xcb
            export AGENT_XEPHYR_DISPLAY="${XEPHYR_DISPLAY}"
            export AGENT_SCREEN_SIZE="${XEPHYR_SCREEN}"
            export AGENT_FULLSCREEN="${XEPHYR_FS}"
            export AGENT_CLIPBOARD="${AGENT_CLIPBOARD:-1}"
            FIRST_START=1
            while true; do
                START_REQ=0
                if [ "${FIRST_START}" -eq 1 ]; then
                    START_REQ=1
                elif [ -f /run/agent-ipc/start-xephyr ] && [ ! -L /run/agent-ipc/start-xephyr ]; then
                    START_REQ=1
                fi
                rm -f /run/agent-ipc/start-xephyr 2>/dev/null || true
                if [ "${START_REQ}" -eq 1 ]; then
                    FIRST_START=0
                    /usr/bin/python3 /usr/local/bin/xephyr-host.py 2>&1 || true
                    rm -f "/tmp/.X11-unix/X${XEPHYR_DISPLAY#:}" "/tmp/.X${XEPHYR_DISPLAY#:}-lock" 2>/dev/null || true
                    echo "[opensnitch-ui] Monitor virtuale ${XEPHYR_DISPLAY} chiuso. In attesa di richiesta di riavvio da un'app grafica..."
                fi
                sleep 0.5
            done
        ) &
    else
        (
            unset DBUS_SESSION_BUS_ADDRESS
            while true; do
                Xephyr "${XEPHYR_DISPLAY}" -screen "${XEPHYR_SCREEN}" -resizeable -host-cursor -ac -nolisten tcp -iglx \
                    +extension RANDR +extension GLX +extension RENDER -title "Agent-Box Virtual Monitor (${XEPHYR_DISPLAY})" 2>&1 || true
                sleep 2
            done
        ) &
    fi
fi

echo "[opensnitch-ui] Avvio interfaccia grafica su socket unix://${SOCKET_PATH} ..."

# Non usare exec: evita PID 1 per non collidere su D-Bus org.kde.StatusNotifierItem-1-1 nella tray bar dell'host
/usr/bin/python3 /usr/local/bin/opensnitch-launcher.py --socket "unix://${SOCKET_PATH}"
