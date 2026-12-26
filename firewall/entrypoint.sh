#!/bin/sh
set -eu

RULES_DIR="/etc/opensnitchd/rules"
SOCKET_DIR="/run/opensnitch"
SOCKET_PATH="${SOCKET_DIR}/osui.sock"
CUSTOM_HOSTS_FILE="/etc/agent-box/hosts"
RULE_TS="2026-01-01T00:00:00.000000Z"
mkdir -p "${RULES_DIR}" "${SOCKET_DIR}"

echo "[firewall] Configurazione iptables Fail-Closed (0ms race window, nessun traffico senza OpenSnitch)..."

# Seleziona il backend iptables funzionante (nft o legacy, per compatibilità tra kernel/distro diverse)
IPT="iptables"
IP6T="ip6tables"
if ! "${IPT}" -t mangle -L >/dev/null 2>&1; then
    if command -v iptables-legacy >/dev/null 2>&1 && iptables-legacy -t mangle -L >/dev/null 2>&1; then
        echo "[firewall] iptables (nft) non supportato dal kernel host, fallback su iptables-legacy."
        IPT="iptables-legacy"
        IP6T="ip6tables-legacy"
    else
        echo "[firewall] ERRORE CRITICO: né iptables-nft né iptables-legacy funzionano in questo container."
        echo "[firewall] Verifica che i moduli kernel (nf_tables / ip_tables, iptable_mangle, xt_NFQUEUE) siano disponibili sull'host."
        exit 1
    fi
fi

# 1. Hardening sysctl di rete (anti-NAT-Slipstreaming / conntrack helper, anti-ICMP-redirect, anti-source-routing e blocco IPv6 Fail-Closed)
sysctl -qw net.netfilter.nf_conntrack_helper=0 2>/dev/null || true
sysctl -qw net.ipv4.conf.all.accept_redirects=0 2>/dev/null || true
sysctl -qw net.ipv4.conf.default.accept_redirects=0 2>/dev/null || true
sysctl -qw net.ipv4.conf.all.send_redirects=0 2>/dev/null || true
sysctl -qw net.ipv4.conf.default.send_redirects=0 2>/dev/null || true
sysctl -qw net.ipv4.conf.all.accept_source_route=0 2>/dev/null || true
sysctl -qw net.ipv4.conf.default.accept_source_route=0 2>/dev/null || true
if [ -e /proc/net/if_inet6 ]; then
    # Tenta disabilitazione sysctl se non già applicata da Docker
    sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null || true
    sysctl -qw net.ipv6.conf.default.disable_ipv6=1 2>/dev/null || true
    if "${IP6T}" -L >/dev/null 2>&1; then
        "${IP6T}" -F
        "${IP6T}" -X
        "${IP6T}" -t mangle -F 2>/dev/null || true
        "${IP6T}" -t mangle -P OUTPUT DROP 2>/dev/null || true
        "${IP6T}" -t mangle -A OUTPUT -o lo -j ACCEPT 2>/dev/null || true
        "${IP6T}" -P INPUT DROP
        "${IP6T}" -P FORWARD DROP
        "${IP6T}" -P OUTPUT DROP
        "${IP6T}" -A INPUT -i lo -j ACCEPT
        "${IP6T}" -A OUTPUT -o lo -j ACCEPT
    elif [ -s /proc/net/if_inet6 ] && grep -qv ' lo$' /proc/net/if_inet6 2>/dev/null; then
        echo "[firewall] ERRORE CRITICO (Fail-Closed): IPv6 è attivo su un'interfaccia di rete ma ip6tables non è funzionante!"
        exit 1
    fi
fi

# 2. Blocca IMMEDIATAMENTE IPv4 (0ms race window durante il bootstrap delle regole .env)
"${IPT}" -F
"${IPT}" -X
"${IPT}" -t mangle -F
"${IPT}" -P INPUT DROP
"${IPT}" -P FORWARD DROP
"${IPT}" -P OUTPUT DROP

# INPUT: consenti loopback e connessioni già stabilite/approvate
"${IPT}" -A INPUT -i lo -j ACCEPT
"${IPT}" -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# OUTPUT temporaneo di bootstrap: consente SOLO a uid 0 (questo script nel firewall) le query DNS porta 53;
# qualsiasi pacchetto dall'agente (UID non-root) è DROPPATO fin dal millisecondo zero.
"${IPT}" -A OUTPUT -o lo -j ACCEPT
"${IPT}" -A OUTPUT -m owner --uid-owner 0 -p udp --dport 53 -j ACCEPT
"${IPT}" -A OUTPUT -m owner --uid-owner 0 -p tcp --dport 53 -j ACCEPT

# Tronca eventuali connessioni conntrack preesistenti (es. dopo cambio profilo con ./agent-box.sh fw-profile)
if command -v conntrack >/dev/null 2>&1; then
    conntrack -F >/dev/null 2>&1 || true
fi

# 3. Regola permanente OpenSnitch per traffico loopback (127.0.0.0/8 ESCLUSO 127.0.0.11,
#    che è il proxy DNS embedded di Docker verso l'esterno e va regolato da AUTO_DNS).
#    Generata con jq -n per garantire escaping JSON 100% valido e immune da injection.
LOOPBACK_NO_DOCKER_DNS_REGEX='^127\.(0\.0\.([0-9]|10|1[2-9]|[2-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])|0\.([1-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])|([1-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5]))$'
jq -n \
    --arg ts "${RULE_TS}" \
    --arg rx "${LOOPBACK_NO_DOCKER_DNS_REGEX}" \
    '{
      created: $ts,
      updated: $ts,
      name: "000-allow-loopback",
      description: "Consenti traffico loopback interno (127.0.0.0/8 escluso il proxy DNS esterno Docker 127.0.0.11)",
      enabled: true,
      precedence: true,
      nolog: false,
      action: "allow",
      duration: "always",
      operator: {
        type: "regexp",
        operand: "dest.ip",
        data: $rx,
        sensitive: false
      }
    }' > "${RULES_DIR}/000-allow-loopback.json"

# 4. Gestione AUTO_DNS: consente la porta 53 ESCLUSIVAMENTE verso i nameserver di sistema (/etc/resolv.conf),
#    impedendo esfiltrazione dati / reverse shell TCP o UDP su porta 53 verso server esterni arbitrari!
if [ "${AUTO_DNS:-1}" = "1" ]; then
    RESOLVERS="$(awk '/^[[:space:]]*nameserver[[:space:]]+/ {print $2}' /etc/resolv.conf 2>/dev/null | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$' | awk '!seen[$0]++' || true)"
    if [ -z "${RESOLVERS}" ]; then
        RESOLVERS="127.0.0.11"
    fi
    RES_COUNT="$(printf '%s\n' "${RESOLVERS}" | wc -l | tr -d ' ')"
    echo "[firewall] AUTO_DNS=1 attivo: consentito DNS (porta 53) SOLO verso resolver di sistema ($(printf '%s' "${RESOLVERS}" | paste -sd',' -))."
    if [ "${RES_COUNT}" -eq 1 ]; then
        DNS_OP_TYPE="simple"
        DNS_OP_DATA="${RESOLVERS}"
    else
        DNS_OP_TYPE="regexp"
        DNS_OP_DATA="^($(printf '%s\n' "${RESOLVERS}" | sed 's/\./\\./g' | paste -sd'|' -))$"
    fi
    jq -n \
        --arg ts "${RULE_TS}" \
        --arg op_type "${DNS_OP_TYPE}" \
        --arg op_data "${DNS_OP_DATA}" \
        '{
          created: $ts,
          updated: $ts,
          name: "001-auto-dns",
          description: "Consenti risoluzione DNS (porta 53) esclusivamente verso i nameserver di sistema",
          enabled: true,
          precedence: true,
          nolog: false,
          action: "allow",
          duration: "always",
          operator: {
            type: "list",
            operand: "list",
            data: "",
            sensitive: false,
            list: [
              {type: "regexp", operand: "protocol", data: "^(udp|tcp)$", sensitive: false},
              {type: $op_type, operand: "dest.ip", data: $op_data, sensitive: false},
              {type: "simple", operand: "dest.port", data: "53", sensitive: false}
            ]
          }
        }' > "${RULES_DIR}/001-auto-dns.json"
else
    echo "[firewall] AUTO_DNS=0: anche ogni singola query DNS (incluso 127.0.0.11:53) richiede approvazione su OpenSnitch."
    rm -f "${RULES_DIR}/001-auto-dns.json"
fi

# 5. Regole ad-hoc prioritarie (010..019, precedence: true) per gli endpoint di rete
#    configurati in .env (OLLAMA_HOST, OLLAMA_API_BASE, OLLAMA_HOSTS, LOCAL_LLM_BASE_URL, OPENAI_BASE_URL).
rm -f "${RULES_DIR}"/002-allow-ollama.json "${RULES_DIR}"/01*-allow-env-*.json

is_ipv4() {
    printf '%s\n' "$1" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'
}

is_safe_hostname() {
    printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9._-]+$'
}

resolve_ipv4_list() {
    _host="$1"
    _local_ips="$({
        if [ -r "${CUSTOM_HOSTS_FILE}" ]; then
            awk -v h="${_host}" '
                /^[[:space:]]*#/ || NF < 2 { next }
                {
                    ip = $1
                    if (ip ~ /^([0-9]{1,3}\.){3}[0-9]{1,3}$/) {
                        for (i = 2; i <= NF; i++) {
                            if (tolower($i) == tolower(h)) {
                                print ip
                            }
                        }
                    }
                }
            ' "${CUSTOM_HOSTS_FILE}" 2>/dev/null || true
        fi
        if [ -r /etc/hosts ]; then
            awk -v h="${_host}" '
                /^[[:space:]]*#/ || NF < 2 { next }
                {
                    ip = $1
                    if (ip ~ /^([0-9]{1,3}\.){3}[0-9]{1,3}$/) {
                        for (i = 2; i <= NF; i++) {
                            if (tolower($i) == tolower(h)) {
                                print ip
                            }
                        }
                    }
                }
            ' /etc/hosts 2>/dev/null || true
        fi
    } | awk '!seen[$0]++')"

    if [ -n "${_local_ips}" ]; then
        printf '%s\n' "${_local_ips}"
        return 0
    fi

    if command -v timeout >/dev/null 2>&1; then
        timeout 2 getent ahostsv4 "${_host}" 2>/dev/null | awk '{print $1}' | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$' | awk '!seen[$0]++' || true
    else
        getent ahostsv4 "${_host}" 2>/dev/null | awk '{print $1}' | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$' | awk '!seen[$0]++' || true
    fi
}

write_env_endpoint_rule() {
    _rule_name="$1"
    _desc="$2"
    _operand="$3"
    _op_type="$4"
    _target="$5"
    _port="$6"
    jq -n \
        --arg ts "${RULE_TS}" \
        --arg name "${_rule_name}" \
        --arg desc "${_desc}" \
        --arg op_type "${_op_type}" \
        --arg operand "${_operand}" \
        --arg target "${_target}" \
        --arg port "${_port}" \
        '{
          created: $ts,
          updated: $ts,
          name: $name,
          description: $desc,
          enabled: true,
          precedence: true,
          nolog: false,
          action: "allow",
          duration: "always",
          operator: {
            type: "list",
            operand: "list",
            data: "",
            sensitive: false,
            list: [
              {type: $op_type, operand: $operand, data: $target, sensitive: false},
              {type: "simple", operand: "dest.port", data: $port, sensitive: false}
            ]
          }
        }' > "${RULES_DIR}/${_rule_name}.json"
}

SEEN_ENDPOINTS=" "
add_env_endpoint_rules() {
    _prefix="$1"
    _label="$2"
    _raw_url="$3"
    _default_port="$4"

    _url="$(printf '%s' "${_raw_url}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [ -n "${_url}" ] || return 0

    _scheme=""
    _rest="${_url}"
    case "${_url}" in
        https://*)
            _scheme="https"
            _rest="${_url#https://}"
            ;;
        http://*)
            _scheme="http"
            _rest="${_url#http://}"
            ;;
        *://*)
            _scheme="${_url%%://*}"
            _rest="${_url#*://}"
            ;;
    esac

    _authority="${_rest%%/*}"
    _authority="${_authority%%\?*}"
    _authority="${_authority%%\#*}"
    _authority="${_authority##*@}"
    [ -n "${_authority}" ] || return 0

    case "${_authority}" in
        \[*)
            echo "[firewall] AVVISO: endpoint ${_label} '${_raw_url}' usa IPv6 (bloccato), salto regola."
            return 0
            ;;
    esac

    _host="${_authority}"
    _port=""
    case "${_authority}" in
        *:*)
            _host="${_authority%:*}"
            _port="${_authority##*:}"
            ;;
    esac

    if [ -z "${_port}" ]; then
        if [ "${_scheme}" = "https" ]; then
            _port="443"
        elif [ "${_scheme}" = "http" ]; then
            _port="80"
        else
            _port="${_default_port}"
        fi
    fi

    # Validazione rigorosa host (solo caratteri DNS/IP validi, zero JSON/regex injection) e porta
    if [ -z "${_host}" ] || ! is_safe_hostname "${_host}" || ! printf '%s\n' "${_port}" | grep -Eq '^[0-9]{1,5}$' || [ "${_port}" -lt 1 ] || [ "${_port}" -gt 65535 ]; then
        echo "[firewall] AVVISO: endpoint ${_label} non valido ('${_raw_url}'), salto regola."
        return 0
    fi

    # Loopback interno è già consentito da 000-allow-loopback
    case "${_host}" in
        localhost|127.0.0.1)
            return 0
            ;;
    esac

    _dedup_key="${_host}:${_port}"
    case "${SEEN_ENDPOINTS}" in
        *" ${_dedup_key} "*)
            return 0
            ;;
    esac
    SEEN_ENDPOINTS="${SEEN_ENDPOINTS}${_dedup_key} "

    if is_ipv4 "${_host}"; then
        write_env_endpoint_rule \
            "${_prefix}-ip" \
            "Priorita .env (${_label}): consenti ${_host}:${_port}" \
            "dest.ip" "simple" "${_host}" "${_port}"
        echo "[firewall] Regola prioritaria .env (${_label}): consenti IP ${_host}:${_port}"
    else
        write_env_endpoint_rule \
            "${_prefix}-host" \
            "Priorita .env (${_label}): consenti host ${_host}:${_port}" \
            "dest.host" "simple" "${_host}" "${_port}"
        echo "[firewall] Regola prioritaria .env (${_label}): consenti host ${_host}:${_port}"

        _ips="$(resolve_ipv4_list "${_host}")"
        if [ -n "${_ips}" ]; then
            _ip_count="$(printf '%s\n' "${_ips}" | wc -l | tr -d ' ')"
            if [ "${_ip_count}" -eq 1 ]; then
                write_env_endpoint_rule \
                    "${_prefix}-ip" \
                    "Priorita .env (${_label}): consenti ${_host} -> ${_ips}:${_port}" \
                    "dest.ip" "simple" "${_ips}" "${_port}"
                echo "[firewall] Regola prioritaria .env (${_label}): consenti IP risolto ${_ips}:${_port} (${_host})"
            else
                _ip_regex="^($(printf '%s\n' "${_ips}" | sed 's/\./\\./g' | paste -sd'|' -))$"
                write_env_endpoint_rule \
                    "${_prefix}-ip" \
                    "Priorita .env (${_label}): consenti ${_host} -> IP risolti:${_port}" \
                    "dest.ip" "regexp" "${_ip_regex}" "${_port}"
                echo "[firewall] Regola prioritaria .env (${_label}): consenti IP risolti (${_ip_count}) per ${_host}:${_port}"
            fi
        fi
    fi
}

add_env_endpoint_list() {
    _list_prefix="$1"
    _list_label="$2"
    _list_raw="$3"
    _list_default_port="$4"

    _normalized="$(printf '%s' "${_list_raw}" | tr ';' ',')"
    _idx=0
    _old_ifs="${IFS}"
    IFS=','
    for _item in ${_normalized}; do
        IFS="${_old_ifs}"
        _trimmed="$(printf '%s' "${_item}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        if [ -n "${_trimmed}" ]; then
            _idx=$((_idx + 1))
            if [ "${_idx}" -eq 1 ]; then
                add_env_endpoint_rules "${_list_prefix}" "${_list_label}" "${_trimmed}" "${_list_default_port}"
            else
                add_env_endpoint_rules "${_list_prefix}-${_idx}" "${_list_label}#${_idx}" "${_trimmed}" "${_list_default_port}"
            fi
        fi
        IFS=','
    done
    IFS="${_old_ifs}"
}

if [ "${AUTO_ALLOW_ENV_ENDPOINTS:-1}" = "1" ]; then
    DEFAULT_OLLAMA_PORT="${OLLAMA_PORT:-11434}"
    DEFAULT_OLLAMA_URL="http://host.docker.internal:${DEFAULT_OLLAMA_PORT}"

    if [ -n "${OLLAMA_HOST:-}" ]; then
        if [ "${AUTO_ALLOW_OLLAMA:-1}" = "1" ] || [ "${OLLAMA_HOST}" != "${DEFAULT_OLLAMA_URL}" ]; then
            add_env_endpoint_list "010-allow-env-ollama" "OLLAMA_HOST" "${OLLAMA_HOST}" "${DEFAULT_OLLAMA_PORT}"
        fi
    fi
    if [ -n "${OLLAMA_API_BASE:-}" ]; then
        if [ "${AUTO_ALLOW_OLLAMA:-1}" = "1" ] || [ "${OLLAMA_API_BASE}" != "${DEFAULT_OLLAMA_URL}" ]; then
            add_env_endpoint_list "011-allow-env-ollama-api" "OLLAMA_API_BASE" "${OLLAMA_API_BASE}" "${DEFAULT_OLLAMA_PORT}"
        fi
    fi
    if [ -n "${OLLAMA_HOSTS:-}" ]; then
        add_env_endpoint_list "010-allow-env-ollama-extra" "OLLAMA_HOSTS" "${OLLAMA_HOSTS}" "${DEFAULT_OLLAMA_PORT}"
    fi
    if [ -n "${LOCAL_LLM_BASE_URL:-}" ]; then
        add_env_endpoint_list "012-allow-env-local-llm" "LOCAL_LLM_BASE_URL" "${LOCAL_LLM_BASE_URL}" "80"
    fi
    if [ -n "${OPENAI_BASE_URL:-}" ]; then
        add_env_endpoint_list "013-allow-env-openai-base" "OPENAI_BASE_URL" "${OPENAI_BASE_URL}" "443"
    fi
fi

# 6. Attiva MANGLE OUTPUT Fail-Closed e rimuove le regole temporanee di bootstrap DNS su filter OUTPUT
# Anche se opensnitchd non è ancora partito, crasha o rimuove la sua regola NFQUEUE,
# nessun pacchetto NEW può uscire perché la policy della catena mangle OUTPUT è DROP.
"${IPT}" -t mangle -P OUTPUT DROP
# Scarta immediatamente pacchetti fuori stato / malformati prima di ESTABLISHED,RELATED
"${IPT}" -t mangle -A OUTPUT -m conntrack --ctstate INVALID -j DROP
# Non esentare tutto -o lo in mangle OUTPUT: 127.0.0.11:53 (Docker DNS) transita su lo prima del DNAT
# e DEVE passare da NFQUEUE/OpenSnitch così AUTO_DNS=0 può intercettare ogni singola query DNS!
"${IPT}" -t mangle -A OUTPUT -o lo ! -d 127.0.0.11/32 -j ACCEPT
"${IPT}" -t mangle -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
if ! "${IPT}" -t mangle -A OUTPUT -m conntrack --ctstate NEW -j NFQUEUE --queue-num 0; then
    echo "[firewall] ERRORE CRITICO: impossibile creare regola NFQUEUE --queue-num 0."
    echo "[firewall] Assicurati che il modulo kernel 'nfnetlink_queue' / 'xt_NFQUEUE' sia caricato sull'host (es. sudo modprobe nfnetlink_queue xt_NFQUEUE)."
    exit 1
fi
# Ora che mangle OUTPUT è in DROP + NFQUEUE, filter OUTPUT può passare ad ACCEPT
"${IPT}" -F OUTPUT
"${IPT}" -P OUTPUT ACCEPT

echo "[firewall] Attesa avvio socket di opensnitch-ui (${SOCKET_PATH})..."
WAIT_COUNT=0
while [ ! -S "${SOCKET_PATH}" ] && [ "${WAIT_COUNT}" -lt 30 ]; do
    sleep 0.5
    WAIT_COUNT=$((WAIT_COUNT + 1))
done

if [ -S "${SOCKET_PATH}" ]; then
    echo "[firewall] Socket ${SOCKET_PATH} trovato! Connessione a opensnitch-ui pronta."
else
    echo "[firewall] ATTENZIONE: Socket ${SOCKET_PATH} non ancora presente dopo 15s, opensnitchd riproverà in background."
fi

echo "[firewall] Regole iptables attive (mangle OUTPUT):"
"${IPT}" -t mangle -L OUTPUT -n -v

echo "[firewall] Avvio opensnitchd..."
exec /usr/bin/opensnitchd \
    -rules-path "${RULES_DIR}" \
    -ui-socket "unix://${SOCKET_PATH}" \
    -process-monitor-method proc \
    -log-file /dev/stdout
