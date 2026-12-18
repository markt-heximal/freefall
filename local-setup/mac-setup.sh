#!/bin/sh
# Set up Freefall on an Apple silicon Mac so it uses a model on your own
# server (for example LM Studio on a DGX Spark), reached through an SSH tunnel.
# Nothing goes to an outside AI company: the screen goes to your server, and
# your voice is turned into text on this Mac.
#
# Run from inside your copy of the repo:
#   local-setup/mac-setup.sh --server my-spark
#
# Safe to run again: it rebuilds, keeps a backup of any settings file it
# replaces, and reinstalls the tunnel login item.
set -eu

SERVER=""
MODEL="nemotron"
REMOTE_PORT=1234
LOCAL_PORT=11234
SPEECH="whisper:turbo"
LOGIN_TUNNEL=1
LABEL="local.freefall.tunnel"

usage() {
  cat <<EOF
Usage: local-setup/mac-setup.sh --server HOST [options]

  --server HOST       SSH name or address of the model server (required)
  --model NAME        model name in LM Studio on that server (default: $MODEL)
  --remote-port N     LM Studio's port on the server (default: $REMOTE_PORT)
  --local-port N      port on this Mac for the tunnel (default: $LOCAL_PORT)
  --speech MODEL      on-Mac speech model (default: $SPEECH)
  --no-login-tunnel   do not keep the tunnel running at login; start it yourself
EOF
}

say()  { printf '\n==> %s\n' "$*"; }
fail() { printf '\nStopped: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --server) SERVER="${2:-}"; shift 2 ;;
    --model) MODEL="${2:-}"; shift 2 ;;
    --remote-port) REMOTE_PORT="${2:-}"; shift 2 ;;
    --local-port) LOCAL_PORT="${2:-}"; shift 2 ;;
    --speech) SPEECH="${2:-}"; shift 2 ;;
    --no-login-tunnel) LOGIN_TUNNEL=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; fail "unknown option $1" ;;
  esac
done
[ -n "$SERVER" ] || { usage; fail "--server is required"; }

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO"

# 1. This Mac -------------------------------------------------------------
say "Checking this Mac"
[ "$(uname -s)" = "Darwin" ] || fail "this script is for macOS"
[ "$(uname -m)" = "arm64" ] || fail "Freefall supports Apple silicon Macs only (this is $(uname -m))"
MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$MAJOR" -ge 14 ] || fail "Freefall needs macOS 14 or later (this is $(sw_vers -productVersion))"
xcode-select -p >/dev/null 2>&1 || fail "Command Line Tools missing: run 'xcode-select --install', then run this again"
if ! command -v uv >/dev/null 2>&1; then
  command -v python3 >/dev/null 2>&1 || fail "install uv (brew install uv) or Python 3.11+, then run this again"
fi
echo "ok: macOS $(sw_vers -productVersion), Apple silicon, Command Line Tools present"

# 2. The server -----------------------------------------------------------
say "Checking SSH to $SERVER"
if ! ssh -o BatchMode=yes -o ConnectTimeout=10 "$SERVER" true 2>/dev/null; then
  cat >&2 <<EOF

Cannot log in to $SERVER without a prompt. Do this once, then run this again:
  1. ssh $SERVER
     Check the fingerprint it shows against the server's own
     (on the server: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub),
     then answer yes.
  2. If it asks for a password: ssh-copy-id $SERVER
EOF
  exit 1
fi
echo "ok: key login works"
ssh -o BatchMode=yes "$SERVER" "curl -s --max-time 5 http://127.0.0.1:$REMOTE_PORT/v1/models" | grep -q "\"$MODEL\"" \
  || fail "LM Studio on $SERVER (port $REMOTE_PORT) does not list a model named '$MODEL'. Load it in LM Studio, or pass --model."
echo "ok: LM Studio on $SERVER lists '$MODEL'"

# 3. Code and build -------------------------------------------------------
say "Building Freefall (a few minutes)"
git remote get-url upstream >/dev/null 2>&1 \
  || git remote add upstream https://github.com/walidboulanouar/freefall.git
make app

# 4. Speech model ---------------------------------------------------------
say "Downloading the on-Mac speech model $SPEECH"
.venv/bin/freefall speech-model install "$SPEECH"

# 5. Settings -------------------------------------------------------------
say "Writing ~/.config/freefall/config.toml"
CONF_DIR="$HOME/.config/freefall"
CONF="$CONF_DIR/config.toml"
mkdir -p "$CONF_DIR"
if [ -f "$CONF" ]; then
  cp "$CONF" "$CONF.bak-$(date +%Y%m%d-%H%M%S)"
  echo "kept a backup of the old settings next to it"
fi
cat > "$CONF" <<EOF
# Written by local-setup/mac-setup.sh. Everything stays on your own machines.
# Main model: '$MODEL' in LM Studio on $SERVER, through an SSH tunnel
# (this Mac 127.0.0.1:$LOCAL_PORT -> $SERVER 127.0.0.1:$REMOTE_PORT).
# The app has no LM Studio choice: it calls this "Local" (Ollama), and LM Studio
# answers the same requests. A model named here wins over the app's Local default.
provider = "ollama:$MODEL"
reasoning_effort = "none"   # answer without thinking first; much faster for screen work
decider = "local"           # built-in offline safety checker
stt = "$SPEECH"             # voice to text on this Mac; audio never leaves it
grounder = ""               # no outside helper model; use the app's own element list

[base_urls]
ollama = "http://127.0.0.1:$LOCAL_PORT/v1"
lmstudio = "http://127.0.0.1:$LOCAL_PORT/v1"
EOF

# 6. Tunnel ---------------------------------------------------------------
SSH_ARGS="-N -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -L 127.0.0.1:$LOCAL_PORT:127.0.0.1:$REMOTE_PORT $SERVER"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
if [ "$LOGIN_TUNNEL" = 1 ]; then
  say "Installing the tunnel as a login item ($LABEL)"
  mkdir -p "$HOME/Library/LaunchAgents"
  {
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    echo '<plist version="1.0"><dict>'
    echo "  <key>Label</key><string>$LABEL</string>"
    echo '  <key>ProgramArguments</key><array>'
    echo '    <string>/usr/bin/ssh</string>'
    for a in $SSH_ARGS; do echo "    <string>$a</string>"; done
    echo '  </array>'
    echo '  <key>RunAtLoad</key><true/>'
    echo '  <key>KeepAlive</key><true/>'
    echo '  <key>ThrottleInterval</key><integer>15</integer>'
    echo "  <key>StandardErrorPath</key><string>$HOME/Library/Logs/freefall-tunnel.log</string>"
    echo '</dict></plist>'
  } > "$PLIST"
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
  echo "remove later with: launchctl bootout gui/\$(id -u)/$LABEL && rm $PLIST"
else
  say "Starting the tunnel for this session only"
  # shellcheck disable=SC2086
  ssh -f $SSH_ARGS
fi

# 7. Check ----------------------------------------------------------------
say "Checking Freefall can reach '$MODEL'"
i=0
until curl -s --max-time 3 "http://127.0.0.1:$LOCAL_PORT/v1/models" >/dev/null 2>&1; do
  i=$((i + 1)); [ $i -lt 20 ] || fail "the tunnel did not come up; see ~/Library/Logs/freefall-tunnel.log"
  sleep 1
done
.venv/bin/freefall doctor --ping --ping-spec "ollama:$MODEL" | grep -E "ollama|Voice" || true

cat <<EOF

Done. Last steps are yours, in the app:
  1. open "$REPO/app/build/Freefall.app"
  2. On the model page pick Local (there is no LM Studio choice; Local uses the
     server above). It may preselect ChatGPT or another service: change it to
     Local before you accept. The notice will say Local; it means your server.
  3. Settings > Voice: pick $SPEECH.
  4. Allow Freefall (not Terminal) under System Settings > Privacy & Security:
     Screen & System Audio Recording (then Quit & Reopen), Accessibility, Microphone.
  5. Start in Dry-run: it shows where it would click and clicks nothing.
     Esc twice stops everything.
EOF
