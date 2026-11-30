#!/bin/bash
# Install the Bluetooth bridge for one HPRT D35BT printer for the CURRENT macOS user.
# Usage:  sh install.sh [XXXX [PORT]]    e.g.  sh install.sh B3F8 9100 ; sh install.sh  (asks)
#   XXXX = last 4 hex digits of BT_MAC on the printer's self-test label (or the full D35BT-XXXX name)
# Run as a normal user (no sudo). An admin dialog appears only if the shared CUPS queue must be created.
# Every account that prints on this Mac runs this once. Works on macOS 10.12+ (bash 3.2).
set -euo pipefail

PB=/usr/libexec/PlistBuddy
AGENTS="$HOME/Library/LaunchAgents"
TTY=/dev/tty
has_tty() { { : < "$TTY"; } 2>/dev/null; }                       # really openable, not just -r
ask()     { printf '%s ' "$1" > "$TTY"; a=""; read -r a < "$TTY" || true; echo "${a:-$2}"; }

port_of() { "$PB" -c 'Print :EnvironmentVariables:HPRT_PORT' "$1" 2>/dev/null || true; }

# ---- bridge settings: one index per setting ----
# S_DEF = recommended value (times may use ms/s/m). S_TAG: keep = tuned for the D35BT, leave as is; choice = depends on your setup.
S_KEY=( HPRT_FLOW HPRT_CHUNK HPRT_DELAY_MS HPRT_GAP_MS HPRT_DRAIN_MS HPRT_CHAR HPRT_MERGE HPRT_KEEPALIVE_MS HPRT_VERBOSE HPRT_LOG_MAX_KB )
S_DEF=( credit    100        20ms          8ms         250ms         ""        1          15m               0            1024 )
S_TAG=( keep      keep       keep          keep        keep          keep      keep       choice            choice       choice )
S_HELP=(
#HPRT_FLOW
"$(cat <<EOF
flow control: credit | delay | paced
credit:
  sends <HPRT_CHUNK> sized chunk whenever both bluetooth send queue and printer BLE buffer has room
  negotiates <HPRT_CHUNK> with printer, automatically fallback to delay mode if cannot negotiate
  fastest
delay:
  sends <HPRT_CHUNK> sized chunk -> wait for acknowledgement -> wait <HPRT_DELAY_MS>
  slow, but safe
paced:
  sends <HPRT_CHUNK> sized chunk -> wait <HPRT_DELAY_MS>
  no safety check, can loose data if printer falls behind
EOF
)"
#HPRT_CHUNK
"$(cat <<EOF
max bytes per BLE write, 20-100 (over 100 can hang the printer until power-cycled)
only used in delay / paced mode; automatically negotiated in credit mode
EOF
)"
#HPRT_DELAY_MS
"$(cat <<EOF
duration between writes, e.g. 20ms
only used in delay / paced mode
EOF
)"
#HPRT_GAP_MS
"$(cat <<EOF
duration between writes, e.g. 8ms
only used in credit mode @ macOS 10.12 (as the bluetooth send queue does not report when it has room)
EOF
)"
#HPRT_DRAIN_MS
"$(cat <<EOF
duration to wait after a write, until another write is received, before reporting the job as done, e.g. 250ms
ensures the end of job is communicated, otherwise the label may be cut short / not printed at all
EOF
)"
#HPRT_CHAR
"$(cat <<EOF
write characteristic UUID; empty = auto-detect ('-' clears it)
EOF
)"
#HPRT_MERGE
"$(cat <<EOF
1 = merge identical consecutive labels into one CPCL quantity, 0 = off
optimizes transfer speed, especially useful for the BLE low bandwidth
EOF
)"
#HPRT_KEEPALIVE_MS
"$(cat <<EOF
duration to keep the Bluetooth link open after a job, e.g. 30s or 15m
0 = disconnect after every job, use 0 if the printer is shared with another device
EOF
)"
#HPRT_VERBOSE
"$(cat <<EOF
1 = log every credit (~11 KB per label, troubleshooting), 0 = normal
EOF
)"
#HPRT_LOG_MAX_KB
"$(cat <<EOF
rotate the log at this size in KB (min 16); one .bk copy is kept
EOF
)"
)
S_VAL=()

cur_of() { "$PB" -c "Print :EnvironmentVariables:$1" "$PLIST" 2>/dev/null || true; }

is_dur() { case "$1" in HPRT_DELAY_MS|HPRT_GAP_MS|HPRT_DRAIN_MS|HPRT_KEEPALIVE_MS) return 0 ;; esac; return 1; }

to_ms() {  # "10ms" | "10s" | "10m" | "10" (= ms) → milliseconds; fails on anything else
  local v n m
  v="$(printf '%s' "$1" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
  case "$v" in
    *ms) n="${v%ms}"; m=1 ;;                         # checked before *s and *m on purpose
    *s)  n="${v%s}";  m=1000 ;;
    *m)  n="${v%m}";  m=60000 ;;
    *)   n="$v";      m=1 ;;
  esac
  case "$n" in ""|*[!0-9]*) return 1 ;; esac         # whole numbers only: no 1.5s, no negatives
  [ "${#n}" -le 9 ] || return 1                      # guard against absurd values
  echo $(( 10#$n * m ))                              # 10#: "08" is decimal, not invalid octal
}

fmt_ms() {  # 900000 → 15m, 30000 → 30s, 250 → 250ms
  local n="$1"
  if [ "$n" -gt 0 ] && [ $(( n % 60000 )) -eq 0 ]; then echo "$(( n / 60000 ))m"
  elif [ "$n" -gt 0 ] && [ $(( n % 1000 )) -eq 0 ]; then echo "$(( n / 1000 ))s"
  else echo "${n}ms"; fi
}

valid() {  # valid KEY VALUE (VALUE already normalised)
  case "$1:$2" in
    HPRT_FLOW:credit|HPRT_FLOW:delay|HPRT_FLOW:paced) return 0 ;;
    HPRT_FLOW:*) return 1 ;;
    HPRT_MERGE:[01]|HPRT_VERBOSE:[01]) return 0 ;;
    HPRT_MERGE:*|HPRT_VERBOSE:*) return 1 ;;
    HPRT_CHAR:) return 0 ;;
    HPRT_CHAR:*[!0-9A-Fa-f-]*) return 1 ;;
    HPRT_CHAR:*) return 0 ;;
    *:|*:*[!0-9]*) return 1 ;;                       # every other setting is a number
  esac
  case "$1" in
    HPRT_CHUNK)      [ "$2" -ge 20 ] && [ "$2" -le 100 ] ;;
    HPRT_LOG_MAX_KB) [ "$2" -ge 16 ] ;;
    *) return 0 ;;
  esac
}

norm() {  # norm KEY VALUE → value as stored in the plist (times in ms); fails if invalid
  local v="$2"
  if is_dur "$1"; then v="$(to_ms "$v")" || return 1; fi
  valid "$1" "$v" || return 1
  echo "$v"
}

disp() {  # disp KEY STORED_VALUE → what the table shows
  if is_dur "$1"; then fmt_ms "$2"; else echo "${2:-(auto)}"; fi
}

load_settings() {  # $1 = current (existing plist, else recommended) | recommended
  local i k v x
  for i in "${!S_KEY[@]}"; do
    k="${S_KEY[$i]}"; v=""
    if [ "$1" = current ] && [ -f "$PLIST" ]; then v="$(cur_of "$k")"; fi
    if [ -n "$v" ] && x="$(norm "$k" "$v")"; then v="$x"; else v="$(norm "$k" "${S_DEF[$i]}")"; fi
    S_VAL[$i]="$v"
  done
}

show_settings() {
  local i k v d tag note
  echo "Bridge settings:"
  printf '  %-18s %-7s %s\n' "<setting name>" "<value>" "<note>"
  for i in "${!S_KEY[@]}"; do
    k="${S_KEY[$i]}"; v="${S_VAL[$i]}"; d="$(norm "$k" "${S_DEF[$i]}")"
    if [ "${S_TAG[$i]}" = keep ]; then tag="recommended to keep default value"; else tag="user choice - recommended $(disp "$k" "$d")"; fi
    note=""; [ "$v" = "$d" ] || note="   <- recommended: $(disp "$k" "$d")"
    printf '  %-18s %-7s [%s]%s\n' "$k" "$(disp "$k" "$v")" "$tag" "$note"
  done
}

customise() {
  local i k v x d tag hint
  for i in "${!S_KEY[@]}"; do
    k="${S_KEY[$i]}"; d="$(disp "$k" "$(norm "$k" "${S_DEF[$i]}")")"
    if [ "${S_TAG[$i]}" = keep ]; then tag="recommended: leave at $d"; else tag="recommended: $d"; fi
    hint=""; is_dur "$k" && hint=" (use e.g. 250ms, 30s, 15m; no unit = assume ms)"
    printf '\n%s - %s\n  (%s)\n' "$k" "${S_HELP[$i]}" "$tag" > "$TTY"
    while :; do
      v="$(ask "  $k [$(disp "$k" "${S_VAL[$i]}")]:" "$(disp "$k" "${S_VAL[$i]}")")"
      v="$(printf '%s' "$v" | tr -d '[:space:]')"
      [ "$k:$v" != "HPRT_CHAR:-" ] && [ "$k:$v" != "HPRT_CHAR:(auto)" ] || v=""
      if x="$(norm "$k" "$v")"; then v="$x"; break; fi
      echo "  invalid value '$v'$hint" > "$TTY"
    done
    S_VAL[$i]="$v"
  done
  echo > "$TTY"
}

# ---- printer: from argument, or ask until valid ----
norm_suffix() {  # "d35bt-91de " → "91DE"
  printf '%s' "$1" | tr -d '[:space:]' | tr '[:lower:]' '[:upper:]' | sed 's/^D35BT-//'
}
valid_suffix() { case "$1" in [0-9A-F][0-9A-F][0-9A-F][0-9A-F]) return 0 ;; esac; return 1; }
why_invalid_suffix() {  # explain in plain words what is wrong with the answer
  if [ -z "$1" ]; then echo "  '<blank>' is not valid: expecting a 4 character long hexidecimal string."
  elif [ "${#1}" -ne 4 ]; then echo "  '$1' has ${#1} character(s): expecting exactly 4 characters."
  else echo "  '$1' is not valid: expecting only digits 0-9 and letters A-F."
  fi
}

SUFFIX="$(norm_suffix "${1:-}")"
if ! valid_suffix "$SUFFIX"; then
  if ! has_tty; then
    if [ -z "${1:-}" ]; then echo "usage: sh install.sh XXXX [PORT]   (XXXX = last 4 of the printer name)" >&2
    else echo "invalid printer '$1' (expected 4 characters 0-9 / A-F, e.g. 91DE)" >&2; fi
    exit 2
  fi
  [ -z "${1:-}" ] || why_invalid_suffix "$SUFFIX" > "$TTY"
  echo "Printer name is on the printer's label / self-test page, e.g. D35BT-ABCD → ABCD" > "$TTY"
  while :; do
    SUFFIX="$(norm_suffix "$(ask "Printer (last 4 characters):" "")")"
    valid_suffix "$SUFFIX" && break
    why_invalid_suffix "$SUFFIX" > "$TTY"
  done
  echo "using suffix: '$SUFFIX'"
fi

NAME="D35BT-$SUFFIX"                       # HPRT_NAME is case-sensitive: always upper case
LABEL="local.hprt-ble-bridge.$SUFFIX"
PLIST="$AGENTS/$LABEL.plist"

# ---- port: suggest, then validate (argument or answer) until usable ----
OWNPID="$(launchctl print "gui/$(id -u)/$LABEL" 2>/dev/null | awk '/^\tpid = / {print $3}' || true)"

why_invalid_port() {  # why_invalid_port PORT → prints why it can't be used; prints nothing if it's fine
  local p="$1" f pids
  case "$p" in ''|*[!0-9]*) echo "'$p' is not valid: expecting numbers only, e.g. 9100."; return ;; esac
  if [ "${#p}" -gt 5 ] || [ "$((10#$p))" -lt 1024 ] || [ "$((10#$p))" -gt 65535 ]; then
    echo "'$p' is out of range: Use a number from 1024 to 65535, e.g. 9100."; return
  fi
  p=$((10#$p))
  for f in "$AGENTS"/local.hprt-ble-bridge.*.plist; do        # your other printers, even if not running
    [ -e "$f" ] && [ "$f" != "$PLIST" ] || continue
    if [ "$(port_of "$f")" = "$p" ]; then
      f="$(basename "$f" .plist)"; echo "'$p' is already used by your bridge for printer ${f##*.}."; return
    fi
  done
  if nc -z 127.0.0.1 "$p" >/dev/null 2>&1; then               # something is listening (any account)
    pids="$(lsof -nP -t -iTCP:"$p" -sTCP:LISTEN 2>/dev/null || true)"
    if [ -n "$OWNPID" ] && [ "$pids" = "$OWNPID" ]; then return; fi   # this printer's own bridge: fine
    if [ -n "$pids" ]; then
      echo "'$p' is in use by the program '$(ps -o comm= -p "$(echo "$pids" | head -n 1)" | sed 's#.*/##')'."
    else
      echo "'$p' is in use by another program, or by another account logged in on this Mac."
    fi
  fi
}

own=""
if [ -f "$PLIST" ]; then own="$(port_of "$PLIST")"; fi
suggest="${own:-9100}"
while [ -n "$(why_invalid_port "$suggest")" ] && [ "$suggest" -lt 65535 ]; do suggest=$((suggest + 1)); done

PORT="$(printf '%s' "${2:-}" | tr -d '[:space:]')"
why="$( [ -n "$PORT" ] && why_invalid_port "$PORT" || true )"
if [ -z "$PORT" ] || [ -n "$why" ]; then
  if ! has_tty; then                                          # no one to ask
    if [ -z "$PORT" ]; then PORT="$suggest"; why="$(why_invalid_port "$PORT")"; fi
    [ -z "$why" ] || { echo "port: $why" >&2; exit 2; }
  else
    [ -z "$why" ] || echo "  $why" > "$TTY"
    echo "Each printer needs its own network port. The suggested one is free." > "$TTY"
    while :; do
      PORT="$(printf '%s' "$(ask "Port [$suggest]:" "$suggest")" | tr -d '[:space:]')"
      why="$(why_invalid_port "$PORT")"
      [ -n "$why" ] || break
      echo "  $why" > "$TTY"
    done
  fi
fi
PORT=$((10#$PORT))                                            # "09100" → 9100, so the plist and queue URI match
echo "using port: $PORT"

UIDN="$(id -u)"
QUEUE="HPRT_D35BT_$SUFFIX"
BIN="$HOME/bin/hprt-ble-bridge"
LOGDIR="$HOME/Library/Logs"
LOG="$LOGDIR/hprt-ble-bridge-$SUFFIX.log"
SRC="$(cd "$(dirname "$0")" && pwd)"
echo "Printer: $NAME   port: $PORT   queue: $QUEUE   user: $(id -un)"

# ---- 0. preflight ----
[ "$UIDN" -ne 0 ] || { echo "Do not run with sudo/as root: the bridge must belong to the logged-in user."; exit 1; }
command -v swiftc >/dev/null 2>&1 || { echo "swiftc not found: install Command Line Tools (xcode-select --install)"; exit 1; }
[ -f "$SRC/main.swift" ] && [ -f "$SRC/Info.plist" ] || { echo "main.swift / Info.plist not found in $SRC"; exit 1; }
grep -q 'HPRT_PORT' "$SRC/main.swift" || { echo "main.swift lacks HPRT_PORT support"; exit 1; }

# Another printer's agent of THIS user configured for the same port (even if it is not running right now)?
for p in "$AGENTS"/local.hprt-ble-bridge.*.plist; do
  [ -e "$p" ] || continue
  [ "$p" = "$PLIST" ] && continue
  other="$("$PB" -c 'Print :EnvironmentVariables:HPRT_PORT' "$p" 2>/dev/null || true)"
  if [ "$other" = "$PORT" ]; then
    echo "Port $PORT is already assigned to $(basename "$p" .plist). Pick another port, e.g. $((PORT+1))."; exit 1
  fi
done

# Port held by anything other than THIS printer's own running bridge? Checked before touching anything.
OWNPID="$(launchctl print "gui/$UIDN/$LABEL" 2>/dev/null | awk '/^\tpid = / {print $3}' || true)"
HOLDERS="$(lsof -nP -t -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | grep -vx "${OWNPID:-none}" || true)"
if [ -n "$HOLDERS" ]; then
  echo "Port $PORT is already in use:"; lsof -nP -iTCP:"$PORT" -sTCP:LISTEN || true
  echo "If another account is logged in on this Mac, its bridge may hold the port: log it out, or pick another port."
  exit 1
fi

cat <<EOF

======================================================================
1/4 build bridge
======================================================================

EOF

mkdir -p "$HOME/bin" "$AGENTS" "$LOGDIR"
swiftc -O "$SRC/main.swift" -o "$BIN.new" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$SRC/Info.plist"
mv -f "$BIN.new" "$BIN"                      # atomic swap: running bridges keep the old copy until restarted

echo "Binary compiled"

cat <<EOF

======================================================================
2/4 Bluetooth check (one blank label feeds)
======================================================================

EOF
launchctl bootout "gui/$UIDN/$LABEL" 2>/dev/null || true
sleep 1
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Port $PORT is still in use:"; lsof -nP -iTCP:"$PORT" -sTCP:LISTEN || true; exit 1
fi
PROBE="$(mktemp -t hprt-probe)"
trap 'rm -f "$PROBE"' EXIT
printf '! 0 200 200 80 1\r\nFORM\r\nPRINT\r\n' > "$PROBE"
echo "(macOS 10.15+: allow Bluetooth if asked)"
HPRT_NAME="$NAME" HPRT_FLOW=delay "$BIN" send "$PROBE" || { echo "Probe failed: check the name, power-cycle the printer, close phone apps / other Bluetooth tabs, re-run."; exit 1; }

cat <<EOF

======================================================================
3/4 LaunchAgent $LABEL
======================================================================

EOF


load_settings current
show_settings
if has_tty; then
  while :; do
    case "$(ask "$(cat <<EOF
Use these settings? [A]ccept / [r]ecommended / [e]dit
(for the latter two, you can review the new settings before accepting):
EOF
)" a)" in
      [aA]*) break ;;
      [rR]*) load_settings recommended; show_settings ;;
      [eE]*) customise; show_settings ;;
    esac
  done
fi

ENV_XML=""
for i in "${!S_KEY[@]}"; do
  [ -n "${S_VAL[$i]}" ] || continue                  # empty HPRT_CHAR = auto-detect: leave it out
  ENV_XML="$ENV_XML    <key>${S_KEY[$i]}</key><string>${S_VAL[$i]}</string>
"
done

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$BIN</string><string>serve</string></array>
  <key>EnvironmentVariables</key><dict>
    <key>HPRT_NAME</key><string>$NAME</string>
    <key>HPRT_PORT</key><string>$PORT</string>
    <key>HPRT_LOG</key><string>$LOG</string>
$ENV_XML  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
EOF
plutil -lint "$PLIST" >/dev/null || { echo "generated plist is invalid: $PLIST" >&2; exit 1; }
launchctl bootstrap "gui/$UIDN" "$PLIST"

cat <<EOF

======================================================================
4/4 CUPS queue $QUEUE (shared by all accounts)
======================================================================

EOF
if lpstat -v "$QUEUE" 2>/dev/null | grep -q "socket://127.0.0.1:$PORT/?snmp=false\$"; then
  echo "queue already set up"
else
  MODEL="$(lpinfo -m | grep -i 'd35bt' | head -1 | cut -d' ' -f1)"
  [ -n "$MODEL" ] || { echo "HPRT D35BT driver not found: an admin must install it from download.hprt.com"; exit 1; }
  CMD="/usr/sbin/lpadmin -p '$QUEUE' -D 'HPRT D35BT $SUFFIX (Bluetooth)' -v 'socket://127.0.0.1:$PORT/?snmp=false' -m '$MODEL' -o PageSize=Custom.60x40mm -E && /usr/sbin/cupsenable '$QUEUE' && /usr/sbin/cupsaccept '$QUEUE'"
  echo "Asking for an administrator to create the shared print queue…"
  osascript -e "do shell script \"$CMD\" with administrator privileges" >/dev/null || {
    echo "Admin step cancelled or failed: the bridge is installed, but the queue is not."
    echo "Re-run this script and enter an administrator's name and password."; exit 1; }
  echo "queue created"
fi

# Restart this user's other bridges so they run the freshly built binary (do not run during a print job)
for p in "$AGENTS"/local.hprt-ble-bridge.*.plist; do
  [ -e "$p" ] || continue
  l="$(basename "$p" .plist)"; [ "$l" = "$LABEL" ] && continue
  launchctl kickstart -k "gui/$UIDN/$l" 2>/dev/null || true
done

sleep 2; tail -2 "$LOG" 2>/dev/null || true

cat <<EOF

Done. Print to 'HPRT D35BT $SUFFIX (Bluetooth)'.
Create the corresponding print settings (60mm x 40mm paper size / magins 0) and associate them for this printer.

EOF
