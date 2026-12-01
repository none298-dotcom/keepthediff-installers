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

# Where things are, measured from the top-left of the app window's CONTENT (the same on every platform: the window is --size=1100x940).
declare -A SPOT=( [whatsnew]="704 47" [settings]="89 843" [goals]="80 118" [diffs]="78 170" [history]="85 222" )
click() {  # <spot>
  local id geo x y
  for id in $(xdotool search --name "Keep the Diff"); do
    geo=$(xdotool getwindowgeometry --shell "$id" 2>/dev/null); eval "$geo"
    [ "${WIDTH:-0}" -gt 800 ] && break
  done
  read -r dx dy <<< "${SPOT[$1]}"
  x=$((X + dx)); y=$((Y + dy))
  xdotool mousemove "$x" "$y"; sleep 0.3; xdotool click 1
  note "  click $1 at screen $x,$y (window content origin $X,$Y)"
}

scenario() {  # <name> <screen> "<timeline: seconds:shot:name or seconds:click:spot ...>" VAR=val ...
  local name=$1 screen=$2 timeline=$3; shift 3
  note "== scenario $name : $*, screen $screen"
  T_SCEN=$SECONDS
  rm -rf "$DATA"; mkdir -p "$DATA/.local/share/KeepTheDiff"
  [ -n "$SEED" ] && cp "$SEED" "$DATA/.local/share/KeepTheDiff/state.json"
  env HOME="$DATA" XDG_DATA_HOME="$DATA/.local/share" LIBGL_ALWAYS_SOFTWARE=1 "$@" "$APP" --screen="$screen" --size=1100x940 > "$OUT/$name-app.log" 2>&1 &
  local pid=$! step t kind arg id
  # The app takes a while to show on a virtual screen with no graphics card: the clock starts when its window is up.
  for _ in $(seq 1 180); do
    for id in $(xdotool search --name "Keep the Diff" 2>/dev/null); do
      geo=$(xdotool getwindowgeometry --shell "$id" 2>/dev/null); eval "$geo"; [ "${WIDTH:-0}" -gt 800 ] && break 2
    done
    sleep 0.5
  done
  note "  app window up after about $((SECONDS - T_SCEN)) s"
  sleep 2
  local t0=$SECONDS
  for step in $timeline; do
    IFS=: read -r t kind arg <<< "$step"
    while [ $((SECONDS - t0)) -lt "$t" ]; do sleep 0.5; done
    if ! kill -0 "$pid" 2>/dev/null; then note "the app exited before $t s"; break; fi
    if [ "$kind" = shot ]; then import -window root "$OUT/$name-$arg.png"; else click "$arg"; fi
  done
  pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null; sleep 4
  pgrep -x ktd-checkout >/dev/null && { note "payment helper after the app was stopped: STILL RUNNING"; pkill -x ktd-checkout; } || note "payment helper after the app was stopped: gone"
  pkill -x "Keep the Diff" 2>/dev/null; sleep 1
}
shots() { local o=""; for t in "$@"; do o="$o $t:shot:$(printf %02d "$t")s"; done; echo "$o"; }

STUB="${RUNNER_TEMP:-/tmp}/browser-stub.txt"; rm -f "$STUB"
BASE="KTD_CHECKOUT_AUTOSAVE=1 KTD_CHECKOUT_SIM=paid KTD_CHECKOUT_SEND=ok"
paid() {  # <name> "<script>" "<shot seconds>" VAR=val ...
  local name=$1 script=$2 shotlist=$3; shift 3
  local extra=()
  [ -n "$script" ] && extra=("KTD_CHECKOUT_SCRIPT=$script")
  scenario "$name" premium "$(shots $shotlist)" $BASE "${extra[@]}" "$@"
}
ENABLED="38:click:whatsnew 40:shot:after-home 41:click:settings 43:shot:after-settings 44:click:goals 46:shot:after-goals 47:click:history 49:shot:after-history"
FINISH="email=ci-test@example.com,send,close,maybe_later,yes,done"

scenario before goals "8:shot:goals-with-whats-new 9:click:whatsnew 11:shot:goals 12:click:settings 14:shot:settings 15:click:history 17:shot:history 18:click:diffs 20:shot:home"
scenario live premium "$(shots 1 3 6 12 20 28)" KTD_CHECKOUT_AUTOSAVE=1
scenario stall premium "$(shots 0 2 4 7 9 12 14)" KTD_CHECKOUT_AUTOSAVE=1 KTD_CHECKOUT_SIM=stall KTD_CHECKOUT_BROWSER_STUB="$STUB"
note "browser stub file written: $([ -f "$STUB" ] && echo true || echo false)"
paid ty-a-walkname "" "8 11" KTD_CHECKOUT_WALK_NAME=Sam KTD_CHECKOUT_PAID_EMAIL=paid@example.com
paid ty-b-paidname "" "11" KTD_CHECKOUT_PAID_FIRST_NAME=Jamie KTD_CHECKOUT_PAID_EMAIL=paid@example.com
paid ty-c-noname "" "11"
paid ty-d-prefill "" "11" KTD_CHECKOUT_PAID_EMAIL=paid@example.com
paid review "stars,reviewclose" "11 13 15 17 19" KTD_CHECKOUT_PAID_EMAIL=paid@example.com
paid sent "email=ci-test@example.com,send" "15 19"
paid sure1 "close" "14"
paid sure2 "reviewdone,close" "14 18"
paid sure3 "email=ci-test@example.com,send,close" "18 22 26"
paid attach-ask "email=ci-test@example.com,send,close,maybe_later" "22 24 26 28 31" KTD_CHECKOUT_PAID_EMAIL=paid@example.com KTD_CHECKOUT_SIGNED_EMAIL=signed@example.com KTD_CHECKOUT_ATTACH=ok
paid attach-ok "email=ci-test@example.com,send,close,maybe_later,yes" "26 29 32" KTD_CHECKOUT_PAID_EMAIL=paid@example.com KTD_CHECKOUT_SIGNED_EMAIL=signed@example.com KTD_CHECKOUT_ATTACH=ok
paid attach-fail "email=ci-test@example.com,send,close,maybe_later,yes" "26 29 32" KTD_CHECKOUT_PAID_EMAIL=paid@example.com KTD_CHECKOUT_SIGNED_EMAIL=signed@example.com KTD_CHECKOUT_ATTACH=fail
# (ii) the in-app window path: the payment window is open when the (simulated) confirmation arrives.
scenario enabled-window premium "3:shot:window-open 5:shot:window-open-2 7:shot:successful-checkout 11:shot:thank-you $ENABLED" $BASE KTD_CHECKOUT_PAID_EMAIL=paid@example.com KTD_CHECKOUT_SIGNED_EMAIL=signed@example.com KTD_CHECKOUT_ATTACH=ok KTD_CHECKOUT_SCRIPT=$FINISH
# (i) the forced browser path: the window never loads, the browser is stubbed, then the (simulated) confirmation arrives.
rm -f "$STUB"
scenario enabled-browser premium "2:shot:reload 4:shot:browser-fallback 6:shot:successful-checkout 10:shot:thank-you $ENABLED" KTD_CHECKOUT_AUTOSAVE=1 KTD_CHECKOUT_SIM=paid,stall,fast KTD_CHECKOUT_SEND=ok KTD_CHECKOUT_BROWSER_STUB="$STUB" KTD_CHECKOUT_PAID_EMAIL=paid@example.com KTD_CHECKOUT_SIGNED_EMAIL=signed@example.com KTD_CHECKOUT_ATTACH=ok KTD_CHECKOUT_SCRIPT=$FINISH
note done
