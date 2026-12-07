#!/bin/bash
# Sends one Telegram message per boot, through Mailrise (NPM's 8025 stream).
# Run by boot-notify.service, which reads MAILRISE_USER/MAILRISE_PASS from /etc/boot-notify.env.
set -u
: "${MAILRISE_USER:?}" "${MAILRISE_PASS:?}"
RCPT=dockerhost-telegram@mailrise.xyz
host=$(hostname)

# Wait for startup to finish, so failed units are final.
state=$(systemctl is-system-running --wait)
booted=$(date -d "$(uptime -s)" +%s)

# Previous boot: when it ended, and whether systemd got to stop the system (needs a persistent journal).
prev=$(journalctl -b -1 -n 1 -o short-unix -q --no-pager 2>/dev/null | cut -d. -f1)
if [ -n "$prev" ]; then
    down=$(( (booted - prev) / 60 ))
    down=$(printf '%dh%02d' $((down / 60)) $((down % 60)))
    if journalctl -b -1 -q --no-pager -o cat _PID=1 | grep -q 'Stopped target.*Multi-User System'; then
        how="clean shutdown"
    else
        how="NO clean shutdown (crash or power loss?)"
    fi
    previous="$how at $(date -d "@$prev" '+%F %T'), down $down"
else
    previous="unknown (no journal for it)"
fi

iface=$(ip -4 route show default | awk '{print $5; exit}')
addrs=$(ip -4 -o addr show dev "$iface" | awk '{print $4}' | paste -sd' ')
failed=$(systemctl --failed --no-legend --plain | awk '{print $1}' | paste -sd' ')
stopped=$(docker ps -a --filter status=exited --filter status=created --filter status=restarting \
          --format '{{.Names}}' | paste -sd' ')

subject="$host booted: kernel $(uname -r)"
body="Booted: $(date -d "@$booted" '+%F %T') ($state)
Previous boot: $previous
$iface: $addrs
Failed units: ${failed:-none}
Containers: $(docker ps -q | wc -l) running, not running: ${stopped:-none}"

send() {
    curl -sS --max-time 30 --crlf --url "smtp://127.0.0.1:8025/$host" \
        --mail-from "$host@one137.dev" --mail-rcpt "$RCPT" \
        --user "$MAILRISE_USER:$MAILRISE_PASS" -T - <<EOF
From: $host <$host@one137.dev>
To: $RCPT
Date: $(date -R)
Subject: $subject

$body
EOF
}

# NPM and Mailrise may still be starting: retry for ~10 minutes.
for _ in $(seq 60); do
    send && exit 0
    sleep 10
done
exit 1
