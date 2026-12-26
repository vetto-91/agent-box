# 🔒 Agent-Box (Hardened 3-Container Edition — Ubuntu 26.04)

Implementazione Docker Compose ispirata al progetto **agent-box** di Morrolinux ([video di riferimento](https://www.youtube.com/watch?v=vaLkNVDxNP8)), riprogettata su **Ubuntu 26.04 LTS** con **un'architettura a 3 container non privilegiati**, completamente autonoma nella cartella del progetto, rilevamento automatico dell'utente corrente, supporto **iGPU/GPU** e finestre grafiche **Wayland / XWayland / X11** sia per OpenSnitch che per gli agenti AI e le applicazioni del progetto.

> 📖 Per la guida completa su tutti gli agenti supportati, opzioni CLI (`-v`, `--cpus`, `--gpu`, `--display`), modelli locali, certificati HTTPS self-signed, `/etc/hosts` e troubleshooting, consulta **[DOCS.md](DOCS.md)**.

---

## 🏗️ Architettura di Sicurezza (3 Container)

```
┌─────────────────────────────────────────────────────────────────────────┐
│ HOST LINUX (Wayland / XWayland)                                         │
│                                                                         │
│  ┌──────────────────────────┐         ┌──────────────────────────────┐  │
│  │ 1. opensnitch-ui         │         │ 2. firewall (opensnitchd)    │  │
│  │ - Utente host auto-rilev.│ Socket  │ - privileged: false          │  │
│  │ - cap_drop: ALL          │◄───────►│ - CAP_NET_ADMIN / RAW        │  │
│  │ - network_mode: "none"   │  Unix   │ - iptables Fail-Closed (DROP)│  │
│  │ - Wayland nativo + XCB   │         └──────────────▲───────────────┘  │
│  └──────────────────────────┘                        │                  │
│                                       Condivide solo │ network + PID ns │
│                                                      ▼                  │
│                                       ┌──────────────────────────────┐  │
│                                       │ 3. agent (Sandbox AI)        │  │
│                                       │ - Utente host auto-rilevato  │  │
│                                       │ - privileged: false          │  │
│                                       │ - cap_drop: ALL (CapEff = 0) │  │
│                                       │ - no-new-privileges: true    │  │
│                                       │ - read_only: true (rootfs)   │  │
│                                       │ - Vede SOLO /workspace       │  │
│                                       └──────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## 🚀 Avvio Rapido

Non è necessario configurare manualmente `PUID`, `PGID`, `WAYLAND_DISPLAY` o `XDG_RUNTIME_DIR`: lo script `./agent-box.sh` rileva automaticamente l'utente corrente (anche se invocato tramite `sudo`), il socket Wayland (`/run/user/<UID>/wayland-*`), il bus DBus e il cookie XWayland, e ricostruisce automaticamente le immagini se l'UID cambia.

### 1. Avviare e testare il popup di OpenSnitch su Wayland
```bash
cd ~/agent-box
chmod +x agent-box.sh

# Verifica dipendenze sull'host GNU/Linux (Debian/Ubuntu, Fedora, Arch, openSUSE, Alpine):
./agent-box.sh check-deps

# Scarica le immagini precompilate da GitHub Container Registry (oppure compila in locale con ./agent-box.sh build):
./agent-box.sh pull

# Verifica la connessione tra opensnitchd e opensnitch-ui e fa apparire un popup di prova:
./agent-box.sh test-popup
```

### 2. Avviare una sessione isolata su una cartella di progetto
Quando esci da un agente specifico (`claude`, `codex`, `opencode`, ecc.), **rimani automaticamente nella shell interattiva del container** in `/workspace` (digita `exit` per uscire dal container).

```bash
# Apre una shell bash isolata montando /percorso/mio-progetto in /workspace
./agent-box.sh shell /percorso/mio-progetto

# Oppure avvia direttamente uno degli agenti preinstallati:
./agent-box.sh claude /percorso/mio-progetto
./agent-box.sh chatgpt /percorso/mio-progetto   # OpenAI Codex CLI (alias: codex)
./agent-box.sh grok /percorso/mio-progetto      # xAI Grok CLI
./agent-box.sh agy /percorso/mio-progetto       # Google Antigravity CLI
./agent-box.sh pi /percorso/mio-progetto        # Pi Coding Agent
./agent-box.sh gemini /percorso/mio-progetto    # Google Gemini CLI
./agent-box.sh opencode /percorso/mio-progetto
./agent-box.sh aider /percorso/mio-progetto
./agent-box.sh hermes /percorso/mio-progetto    # Hermes Agent (Nous Research)
./agent-box.sh vibe /percorso/mio-progetto      # Mistral Vibe CLI (alias: mistral)

# Oppure avvia direttamente le versioni GUI / Desktop in finestra X11 / XWayland / Wayland:
./agent-box.sh claude-desktop /percorso/mio-progetto    # Claude Desktop ufficiale (alias: claude-gui)
./agent-box.sh chatgpt-desktop /percorso/mio-progetto   # ChatGPT / Codex Desktop ufficiale (alias: codex-desktop, chatgpt-gui)
./agent-box.sh opencode-desktop /percorso/mio-progetto  # OpenCode Desktop / Web GUI (alias: opencode-gui, opencode-web)
./agent-box.sh aider-gui /percorso/mio-progetto         # Aider Browser GUI (alias: aider-desktop)
./agent-box.sh grok-desktop /percorso/mio-progetto      # Grok Desktop App-Mode (alias: grok-gui)
./agent-box.sh gemini-desktop /percorso/mio-progetto    # Gemini Desktop App-Mode (alias: gemini-gui)
./agent-box.sh agy-desktop /percorso/mio-progetto       # Antigravity in finestra grafica dedicata (alias: agy-gui)
./agent-box.sh pi-desktop /percorso/mio-progetto        # Pi Agent in finestra grafica dedicata (alias: pi-gui)
./agent-box.sh hermes-desktop /percorso/mio-progetto    # Hermes Agent in finestra grafica dedicata (alias: hermes-gui)
./agent-box.sh vibe-desktop /percorso/mio-progetto      # Mistral Vibe Desktop ufficiale (alias: vibe-gui / mistral-desktop)
./agent-box.sh firefox /percorso/mio-progetto           # Browser Firefox isolato (anche dalla barra in basso e via xdg-open/$BROWSER)

# Opzioni avanzate (volumi extra sul disco, core CPU, iGPU/GPU, display X11/Wayland, profilo firewall OpenSnitch):
./agent-box.sh -v /percorso/dati:/dati:ro --cpus 4 --gpu auto --display auto --fw-profile solo-provider-ia claude /percorso/mio-progetto

# Cambiare o elencare i profili di regole OpenSnitch (importabili anche da GUI in /home/snitch/opensnitch-profiles):
./agent-box.sh fw-profile list
# Installare pacchetti apt al volo dentro il container (senza privilegi root, salvati in ./agent-home/.local/sysroot):
# (Puoi eseguire "sudo apt install ..." direttamente nella shell del container oppure dall'host:)
./agent-box.sh apt install -y pkg-config libasound2-dev libudev-dev libx11-dev libxkbcommon-dev libwayland-dev
```

### 3. Modelli locali e HTTPS con certificato self-signed
1. **Certificati CA self-signed**: copia i file `.crt` o `.pem` della tua CA locale nella cartella `./certs/`. All'avvio, `agent` li unisce automaticamente al bundle CA in `/tmp/ca-certificates.crt` (compatibile con `read_only: true`) ed esporta `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`, `CURL_CA_BUNDLE` e `NODE_EXTRA_CA_CERTS`.
   - In alternativa, solo per test rapidi su reti fidate, puoi impostare `AGENT_TLS_INSECURE=1` in `.env`.
2. **Endpoint locale OpenAI-compatibile** (LM Studio, vLLM, llama.cpp, Ollama su HTTPS, ecc.): imposta in `.env`:
   - `LOCAL_LLM_BASE_URL=https://192.168.1.50:8443/v1`
   - `LOCAL_LLM_MODEL=qwen2.5-coder:32b`
   - `LOCAL_LLM_API_KEY=local` (opzionale)
   Verranno configurati automaticamente `~/.config/opencode/opencode.json`, `~/.pi/agent/models.json` e il profilo `local` di `~/.codex/config.toml` (`codex --profile local`).

3. **`/etc/hosts` personalizzabile dall'host**: il file `./hosts` (creato automaticamente al primo avvio) è montato su `/etc/hosts` in **sola lettura (`ro`)** dentro `agent` (così l'agente non può alterare la risoluzione dei nomi), mentre puoi aggiungere hostname locali personalizzati modificando `./hosts` dall'host, mantenendo comunque l'aggiornamento automatico di `host.docker.internal`.

### 4. Verificare l'isolamento con l'audit automatico
```bash
./agent-box.sh test-isolation
```

---

## ⚙️ Variabili di Configurazione (`.env`)

| Variabile | Default | Descrizione |
| :--- | :--- | :--- |
| `AUTO_DNS` | `1` | Se `1`, consente automaticamente le query DNS (porta 53) evitando il doppio popup in OpenSnitch (il traffico HTTP/HTTPS/TCP effettivo richiede sempre approvazione). Imposta a `0` per approvare anche ogni singola query DNS. |
| `AUTO_ALLOW_ENV_ENDPOINTS` | `1` | Se `1`, genera automaticamente regole OpenSnitch ad-hoc ad alta priorità (`010..013-allow-env-*`, `precedence: true`) limitate **esclusivamente** a IP/host e porta degli endpoint di rete configurati in `.env` (`OLLAMA_HOST`, `OLLAMA_API_BASE`, `LOCAL_LLM_BASE_URL`, `OPENAI_BASE_URL`), prioritarie anche sui profili restrittivi (es. `solo-internet`, `solo-provider-ia`, `solo-443-ipv4`). |
| `AUTO_ALLOW_OLLAMA` | `1` | Se `1`, crea la regola prioritaria ad-hoc (IP/host + porta esatta) per `OLLAMA_HOST`. Se `0`, richiede conferma per il default `host.docker.internal:11434` (un `OLLAMA_HOST` personalizzato resta comunque prioritario). |
| `OLLAMA_HOST` | `http://host.docker.internal:11434` | Indirizzo del server Ollama primario (host, LAN o container opzionale). Genera la regola prioritaria `010-allow-env-ollama-*` per il solo IP/host e porta configurati. |
| `OLLAMA_HOSTS` | *(vuoto)* | Lista di server Ollama aggiuntivi contemporanei separati da `,` o `;` (es. `http://192.168.1.50:11434,http://192.168.1.51:11434`). Ogni server ottiene la sua regola OpenSnitch prioritaria dedicata e viene aggiunto in OpenCode/Pi. |
| `AGENT_CPUS` | *(tutti)* | Core CPU assegnati al container `agent` (vuoto, `0` o `all` = tutti i core dell'host). |
| `AGENT_EXTRA_VOLUMES` | *(vuoto)* | Volumi extra del progetto sul disco (`host:container[:ro\|rw]`, separati da `,` o `;`), validati contro l'esposizione di path sensibili dell'host. |
| `AGENT_GPU` | `auto` | Accesso iGPU (`/dev/dri`, `/dev/kfd`) e GPU NVIDIA (`auto`, `all`, `igpu`, `nvidia`, `none`). |
| `AGENT_DISPLAY_MODE` | `auto` | Finestre grafiche Wayland / XWayland / X11 per agenti e app del progetto (`auto`, `wayland`, `xwayland`, `x11`, `none`). |
| `AGENT_AUDIO` | `1` | Abilita l'uscita audio per l'agente e le applicazioni del progetto (`0` o `--no-audio` per disabilitare). |
| `AGENT_MIC` | `0` | Microfono **disabilitato e isolato di default** (`0`). Imposta a `1` (o usa `--mic`) per abilitare l'ingresso microfono. |
| `OPENSNITCH_SHOW_MAIN_WINDOW` | `1` | Apre di default la finestra principale di OpenSnitch all'avvio (`0` per lasciarla solo nella system tray). |
| `OPENSNITCH_PROFILE` | *(vuoto)* | Profilo regole OpenSnitch da applicare all'avvio (`interattivo`, `disabilitato`, `solo-lan`, `solo-lan-ia`, `solo-internet`, `solo-provider-ia`, `solo-443-ipv4`). |
