# pipeline-dispatch

The third member of the trio:

| repo | role |
|---|---|
| [`pipeline`](https://github.com/jackypanster/pipeline) | defines the contract: 5-stage state machine + handoff format + git/md state bus + anti-cheat. |
| **`pipeline-dispatch`** (this) | the **human⇄pipeline Telegram bridge**: `notify.sh` forwards [`pipeline-driver`](https://github.com/jackypanster/pipeline-driver) events to Telegram via the local Hermes, so the operator can walk away and is called back only when a halt needs them. (Also hosts the legacy headless-Hermes impl executor — §Legacy.) |
| [`pipeline-dashboard`](https://github.com/jackypanster/pipeline-dashboard) | read-only `board.html` renderer over any `.pipeline/` checkout. |

Zero coupling, as always: nothing here imports or modifies `pipeline` or the driver.
`notify.sh` is a pure consumer of the driver's `NOTIFY_EXEC` hook; the pipeline's
"no scheduler" purity is preserved — nothing here schedules, decides, or merges.

## notify.sh — the walk-away bridge (driver → Telegram)

`pipeline-driver` runs the impl multi-card loop and halts at every contract gate.
While it runs, the operator's terminal shows everything — but the operator has left.
`notify.sh` closes that gap: the driver invokes it (best-effort) after GATE 1, after
every advanced card, and on every halt, and it forwards the event to Telegram through
the local Hermes — the exact send channel `dispatch.sh` has always used.

```bash
# one-time, driver side (~/.config/pipeline-driver/drive.defaults):
NOTIFY_EXEC=$HOME/workspace/pipeline-dispatch/notify.sh
# The driver runs NOTIFY_EXEC under `env -i`, forwarding only PATH, HOME, the
# DRIVE_* context, and names listed in NOTIFY_ENV_ALLOW. Both knobs below are
# therefore DROPPED unless allow-listed here — notify.sh then falls back to the
# telegram / hermes defaults instead of honoring the override.
NOTIFY_ENV_ALLOW="DISPATCH_TG HERMES"
# optional overrides (honored only because they are allow-listed above):
#   DISPATCH_TG=telegram:ops        # default: telegram = bot home channel / your DM
#   HERMES=$HOME/.local/bin/hermes  # default: hermes (must resolve on the forwarded PATH)
```

| event | ping | meaning |
|---|---|---|
| `gate1` | 🟢 drive start | GATE 1 passed, loop running — walk away |
| `card`  | ▶️ card advanced | one card landed (seq/status/next) — loop continues |
| `halt`  | 🛑 driver HALT | reason + `NEXT (human):` step — come back (or relay from the phone) |

Env: `DISPATCH_TG` (default `telegram` = the configured bot's home channel / your DM;
override with `telegram:<name>` or `telegram:<chat_id>`), `HERMES` (default `hermes`).
Both are **dropped by the driver's `env -i` hook launch** unless `drive.defaults`
also sets `NOTIFY_ENV_ALLOW="DISPATCH_TG HERMES"` (see the setup block above) — an
operator who sets `DISPATCH_TG=telegram:ops` without allow-listing it silently gets
the default channel, and an out-of-`PATH` `HERMES` exits 127. Because `PATH` is
forwarded, an allow-listed `HERMES` must be a bare name on that `PATH` or an absolute
path. `test/notify.sh` locks this producer contract (cases 8–9 run under `env -i`).
Contract with the driver, mirrored from its README §Board & review relay:

- **One-way by design.** driver → human only. Nothing flows from here back into the
  driver; no gate moves; GATE 1/2 semantics are byte-identical with the bridge on or
  off. A human→driver remote-command lane (resume from the phone) is a future,
  separately-designed thing — deliberately NOT this script.
- **Best-effort, fail-open on send.** A failed send makes the driver warn once and
  keep looping (the exit code propagates from `hermes`); a broken `NOTIFY_EXEC`
  *config* is the driver's preflight problem and halts BEFORE GATE 1.
- **The ping is a copy for your eyes.** Authoritative state is git — the journal
  tail, never this message. Verify there before acting (same iron rule as
  `dispatch.sh` always had).

Test: `bash test/notify.sh` (hermetic; a stub `hermes` captures the argv).

Portable across **macOS and Ubuntu**: `#!/usr/bin/env bash`, bash 3.2+, no GNU-only
flags.

## Legacy: dispatch.sh — headless Hermes impl executor (superseded)

> **Superseded by [`pipeline-driver`](https://github.com/jackypanster/pipeline-driver)**
> (multi-transport impl loop, GATE 1 spec-rev binding, merge speed-bumps, test
> harness). Kept working for the Hermes-runtime path; no new capabilities land here.
> The sections below are the original contract, unchanged.

The pipeline runs **human-relayed, as designed**. A human copies each
`>>> NEXT … <<< END` handoff to the next executor.

- **prd / arch / task / review** → stay human-relayed, **in Claude Code** (CC). That is
  where the human is *and* where the interview/decision skills live
  (`grill-with-docs`, `grilling`, `domain-modeling`, `think`, `check`). The local Hermes
  does **not** have these — do not try to relay these stages to it.
- **impl** → the long, autonomous `think→code→check→commit` loop. `dispatch.sh` fires
  the Hermes-installed `goal-driven-implementation` headless and pings you on
  done / blocked, so you can **walk away**.

### Usage

```bash
# after `task` has frozen at least one todo card and pushed:
./dispatch.sh ~/workspace/rust-todo-api          # blocks until impl finishes; pings TG
nohup ./dispatch.sh ~/workspace/rust-todo-api &  # or detach and walk away
```

Env overrides:

| var | default | meaning |
|---|---|---|
| `DISPATCH_TG` | `telegram` | bare = the configured bot's **home channel** (here `@agent_m4_bot` → your DM). Override with `telegram:<name>` or `telegram:<chat_id>`. |
| `DISPATCH_TIMEOUT` | `1800` | wall-clock seconds before the impl run is killed |
| `HERMES` | `hermes` | hermes binary |

### What the script guarantees (and what it deliberately does not)

Hardenings, each tracing to a real failure mode:

- **Right repo** — headless `hermes` does *not* `chdir` to the target, so the script
  `cd`s in and asserts `git rev-parse --show-toplevel`, refusing to run against the
  wrong tree.
- **Slot pre-flight** — skipping `prd` skips the contract's only front-of-pipeline
  "all slots resolve" gate, so the script re-checks that `goal-driven-implementation`
  is installed on this runtime before firing.
- **Wall-clock timeout, whole tree** — macOS has no `timeout(1)`; the script runs the job
  under `set -m` (its own process group) and the watchdog sends a negative-PID group
  `kill`, reaping hermes *and* the git/cargo/npm children it spawned — so a timed-out
  impl cannot keep mutating the repo behind your back. Verified on macOS and Ubuntu.
- **Routing from the journal, not stdout** — the impl shim commits its handoff to
  `.pipeline/<feature>/journal.md` (git is the bus); the headless `-Q` stdout final message is
  unreliable (the model may summarize instead of printing the block verbatim). After the run,
  dispatch `git pull`s and routes on the **last `>>> NEXT … <<< END` block in the journal tail**.
  stdout is kept only for failure diagnostics.
- **Exit code is coarse** — a skill `STOP` or a `blocked` card still exits `0`; success
  is decided by parsing the handoff `status`, not the exit code.
- **No guessing** — if the handoff block is absent, the script escalates to Telegram with
  the raw tail instead of inventing a next step.

What it does **not** do, on purpose:

- It does **not** trust any value the model prints. `branch` / `attempts` / `pr` /
  `spec-rev` are authoritative only in **git** — verify them with `git pull` +
  `journal.md` tail + `gh pr view` when you come back for `review`. The forwarded handoff
  is a copy for your eyes.
- It does **not** merge. Merge is a hard human-confirmed gate owned by `pipeline-review`.

### The one discipline: serial single-writer

CC writes the prd/arch/task/review metadata; the dispatched Hermes writes the impl code
and its journal entry — **two writers, never concurrent**. Keep it strictly serial:
CC finishes `task` → pushes → *then* runs `dispatch.sh` → waits for the run (or the TG
ping) → *then* does `review`. Never touch the target repo's git while `dispatch.sh` is
running. Serial execution is the lock; there is no other lock.
