#!/usr/bin/env bash
# Drives the REAL Keep the Diff desktop app (a -PdevTools build, isolated data folder) through the checkout, and photographs it.
# Never pays, never types into Stripe. Dev-only flags (KTD_CHECKOUT_*) are read only by -PdevTools builds.
# Real: the app, its window, the payment window helper, the real hosted Stripe page (unpaid session from the Worker).
# Stubbed: "paid" (KTD_CHECKOUT_SIM=paid), the browser (KTD_CHECKOUT_BROWSER_STUB writes the address to a file).
# Run inside xvfb-run. Usage: real-app-checkout-linux.sh <app launcher> <out-dir> [seed.json]
set -uo pipefail
APP=$(readlink -f "$1"); OUT=$2; SEED=${3:-}
mkdir -p "$OUT"; : > "$OUT/results.txt"
note() { echo "$*" | tee -a "$OUT/results.txt"; }
openbox >/dev/null 2>&1 & sleep 2
DATA="${RUNNER_TEMP:-/tmp}/ktd-data"

scenario() {  # <name> "<shot seconds>" VAR=val ...
  local name=$1 shots=$2; shift 2
  note "== scenario $name : $*, shots at $shots s"
  rm -rf "$DATA"; mkdir -p "$DATA/.local/share/KeepTheDiff"
  [ -n "$SEED" ] && cp "$SEED" "$DATA/.local/share/KeepTheDiff/state.json"
  env HOME="$DATA" XDG_DATA_HOME="$DATA/.local/share" LIBGL_ALWAYS_SOFTWARE=1 "$@" "$APP" --screen=premium --size=1100x860 > "$OUT/$name-app.log" 2>&1 &
  local pid=$! t0=$SECONDS
  for s in $shots; do
    while [ $((SECONDS - t0)) -lt "$s" ]; do sleep 0.5; done
    if ! kill -0 "$pid" 2>/dev/null; then note "the app exited before $s s"; break; fi
    import -window root "$OUT/$name-$(printf %02d "$s")s.png"
  done
  pgrep -x ktd-checkout >/dev/null && note "payment helper present at the end"
  pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null; sleep 4
  pgrep -x ktd-checkout >/dev/null && { note "payment helper after the app was stopped: STILL RUNNING"; pkill -x ktd-checkout; } || note "payment helper after the app was stopped: gone"
  pkill -f "Keep the Diff" 2>/dev/null; sleep 1
}

STUB="${RUNNER_TEMP:-/tmp}/browser-stub.txt"; rm -f "$STUB"
scenario live "7 11 16 24" KTD_CHECKOUT_AUTOSAVE=1
scenario stall "7 10 13 17" KTD_CHECKOUT_AUTOSAVE=1 KTD_CHECKOUT_SIM=stall,fast KTD_CHECKOUT_BROWSER_STUB="$STUB"
note "browser stub file written: $([ -f "$STUB" ] && echo true || echo false)"
scenario paid "8 12 16 20 24 28 32 36 40 44 48" KTD_CHECKOUT_AUTOSAVE=1 KTD_CHECKOUT_SIM=paid KTD_CHECKOUT_PAID_EMAIL=paid@example.com KTD_CHECKOUT_SIGNED_EMAIL=signed@example.com KTD_CHECKOUT_ATTACH=ok KTD_CHECKOUT_SCRIPT=stars,reviewclose,close,back,maybe_later,done
note done
