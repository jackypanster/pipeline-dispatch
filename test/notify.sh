#!/usr/bin/env bash
# Hermetic tests for notify.sh — a stub `hermes` on PATH captures the send argv.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
NOTIFY="$HERE/../notify.sh"
pass=0 fail=0
ok()  { pass=$((pass+1)); echo "ok   $1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n%s\n' "$1" "$2"; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/hermes" <<EOF
#!/bin/sh
printf '%s\n---\n' "\$*" >> "$T/hermes.log"
exit \${HERMES_STUB_RC:-0}
EOF
chmod +x "$T/bin/hermes"
last_send() { awk 'BEGIN{RS="---\n"} {b=$0} END{printf "%s", b}' "$T/hermes.log"; }

ENV_FULL="DRIVE_FEATURE=f DRIVE_BRANCH=main DRIVE_TRANSPORT=herdr DRIVE_WORKDIR=/w \
DRIVE_SEQ=7 DRIVE_STATUS=completed DRIVE_NEXT=review"

# --- 1. gate1: subject + walk-away body + default TG target ---
out=$(env PATH="$T/bin:$PATH" $ENV_FULL bash "$NOTIFY" gate1 2>&1); rc=$?
s=$(last_send)
if [ "$rc" -eq 0 ] && grep -q -- 'send --to telegram -s 🟢 drive start: f' <<<"$s" \
   && grep -q 'you can walk away' <<<"$s" && grep -q 'feature=f branch=main transport=herdr workdir=/w' <<<"$s"; then
  ok "gate1: subject/body/default target"
else bad "gate1 (rc=$rc)" "$s$out"; fi

# --- 2. card: seq/status/next in subject+body ---
env PATH="$T/bin:$PATH" $ENV_FULL bash "$NOTIFY" card >/dev/null 2>&1
s=$(last_send)
if grep -q -- '-s ▶️ card advanced: f seq=7' <<<"$s" && grep -q 'status=completed, next=review' <<<"$s"; then
  ok "card: seq + status + next forwarded"
else bad "card" "$s"; fi

# --- 3. halt: reason + human next-step + git-is-authoritative reminder ---
env PATH="$T/bin:$PATH" $ENV_FULL DRIVE_HALT_REASON="spec-rev changed (AAA -> BBB)" \
  DRIVE_HALT_NEXT="GATE 1 again — read the new frozen test" bash "$NOTIFY" halt >/dev/null 2>&1
s=$(last_send)
if grep -q -- '-s 🛑 driver HALT: f' <<<"$s" && grep -q 'spec-rev changed (AAA -> BBB)' <<<"$s" \
   && grep -q 'NEXT (human): GATE 1 again' <<<"$s" && grep -q 'Authoritative state is git' <<<"$s"; then
  ok "halt: reason + NEXT(human) + authoritative-state reminder"
else bad "halt" "$s"; fi

# --- 4. DISPATCH_TG override reaches --to ---
env PATH="$T/bin:$PATH" $ENV_FULL DISPATCH_TG=telegram:ops bash "$NOTIFY" gate1 >/dev/null 2>&1
s=$(last_send)
if grep -q -- 'send --to telegram:ops -s' <<<"$s"; then
  ok "DISPATCH_TG override honored"
else bad "DISPATCH_TG override" "$s"; fi

# --- 5. unknown event: still sends (❓), never crashes ---
env PATH="$T/bin:$PATH" $ENV_FULL bash "$NOTIFY" reboot >/dev/null 2>&1; rc=$?
s=$(last_send)
if [ "$rc" -eq 0 ] && grep -q -- "-s ❓ driver event 'reboot': f" <<<"$s"; then
  ok "unknown event: forwarded, not fatal"
else bad "unknown event (rc=$rc)" "$s"; fi

# --- 6. hermes failure propagates (driver's warn-once path needs the non-zero) ---
out=$(env PATH="$T/bin:$PATH" $ENV_FULL HERMES_STUB_RC=3 bash "$NOTIFY" gate1 2>&1); rc=$?
if [ "$rc" -eq 3 ]; then
  ok "hermes exit code propagates ($rc)"
else bad "rc propagation (rc=$rc)" "$out"; fi

# --- 7. no event arg: usage error, non-zero, no send ---
: > "$T/hermes.log"
out=$(env PATH="$T/bin:$PATH" bash "$NOTIFY" 2>&1); rc=$?
if [ "$rc" -ne 0 ] && grep -q 'usage: notify.sh' <<<"$out" && [ ! -s "$T/hermes.log" ]; then
  ok "missing event: usage error, nothing sent"
else bad "missing event (rc=$rc)" "$out"; fi

# Producer contract: pipeline-driver invokes NOTIFY_EXEC under `env -i`, forwarding
# only PATH, HOME, the DRIVE_* context, and names allow-listed via NOTIFY_ENV_ALLOW.
# Cases 1–7 inherit the ambient env; 8–9 do not — they reproduce the driver's scrub
# and prove the DISPATCH_TG / HERMES knobs compose with the documented wiring.

# --- 8. producer env -i: an allow-listed DISPATCH_TG survives the scrub → --to ---
out=$(env -i PATH="$T/bin:$PATH" HOME="$HOME" \
  DRIVE_FEATURE=f DRIVE_BRANCH=main DRIVE_TRANSPORT=herdr DRIVE_WORKDIR=/w \
  DRIVE_SEQ=7 DRIVE_STATUS=completed DRIVE_NEXT=review \
  DISPATCH_TG=telegram:ops bash "$NOTIFY" gate1 2>&1); rc=$?
s=$(last_send)
if [ "$rc" -eq 0 ] && grep -q -- 'send --to telegram:ops -s' <<<"$s"; then
  ok "producer env -i: allow-listed DISPATCH_TG reaches --to"
else bad "producer env -i allow-list (rc=$rc)" "$s$out"; fi

# --- 9. producer env -i, the failure mode the review flagged: the same invocation
#     WITHOUT the allow-listed DISPATCH_TG falls back to the default target
#     (telegram), never silently inherits a stray ambient value nor 127s on HERMES. ---
out=$(env -i PATH="$T/bin:$PATH" HOME="$HOME" \
  DRIVE_FEATURE=f DRIVE_BRANCH=main DRIVE_TRANSPORT=herdr DRIVE_WORKDIR=/w \
  DRIVE_SEQ=7 DRIVE_STATUS=completed DRIVE_NEXT=review \
  bash "$NOTIFY" gate1 2>&1); rc=$?
s=$(last_send)
if [ "$rc" -eq 0 ] && grep -q -- 'send --to telegram -s 🟢 drive start: f' <<<"$s"; then
  ok "producer env -i: un-allow-listed DISPATCH_TG falls back to default target"
else bad "producer env -i fallback (rc=$rc)" "$s$out"; fi

echo "----"
echo "passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
