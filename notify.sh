#!/usr/bin/env bash
#
# notify.sh — the pipeline-driver NOTIFY_EXEC adapter: forward drive events to
# Telegram through the local Hermes (the same send channel dispatch.sh has always
# used). This is the walk-away half of the bridge, strictly ONE-WAY driver→human:
# nothing flows back into the driver, no gate moves. (A human→driver remote-command
# lane is a future, separately-designed thing — deliberately NOT this script.)
#
# Wire-up (driver side, ~/.config/pipeline-driver/drive.defaults):
#   NOTIFY_EXEC=$HOME/workspace/pipeline-dispatch/notify.sh
# The driver invokes it best-effort after GATE 1, after every advanced card, and on
# every halt: event in $1 (gate1|card|halt), context in DRIVE_* env (pipeline-driver
# README §Board & review relay). A non-zero exit here makes the driver warn once and
# keep going — never the other way round.
#
# Env: DISPATCH_TG  Telegram target (default: telegram = bot home channel / your DM)
#      HERMES       hermes binary   (default: hermes on PATH)
#
# Portable: bash 3.2+ (macOS default) and Ubuntu; no GNU-only flags.

set -euo pipefail

EVENT="${1:?usage: notify.sh <gate1|card|halt>  (context arrives in DRIVE_* env — set as pipeline-driver NOTIFY_EXEC, not run by hand)}"
TG="${DISPATCH_TG:-telegram}"
HERMES="${HERMES:-hermes}"

F="${DRIVE_FEATURE:-?}"
ctx="feature=$F branch=${DRIVE_BRANCH:-?} transport=${DRIVE_TRANSPORT:-?} workdir=${DRIVE_WORKDIR:-?}"

case "$EVENT" in
  gate1)
    subj="🟢 drive start: $F"
    body="GATE 1 passed — the impl loop is running; you can walk away.
Pings ahead: ▶️ per advanced card, then 🛑 on the halt that needs you.
$ctx" ;;
  card)
    subj="▶️ card advanced: $F seq=${DRIVE_SEQ:-?}"
    body="journal at seq=${DRIVE_SEQ:-?} (status=${DRIVE_STATUS:-?}, next=${DRIVE_NEXT:-?}) — loop continues.
$ctx" ;;
  halt)
    subj="🛑 driver HALT: $F"
    body="${DRIVE_HALT_REASON:-unknown halt reason}
NEXT (human): ${DRIVE_HALT_NEXT:-inspect the driver terminal}
seq=${DRIVE_SEQ:-?} status=${DRIVE_STATUS:-?} $ctx
Authoritative state is git (the journal tail), not this ping — verify there." ;;
  *)
    subj="❓ driver event '$EVENT': $F"
    body="$ctx" ;;
esac

# exec: hermes' exit code IS this adapter's exit code — the driver treats non-zero
# as "ping failed" (warn once, keep looping).
exec "$HERMES" send --to "$TG" -s "$subj" "$body"
