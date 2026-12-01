#!/usr/bin/env bash
# Proves the forced-browser fallback brings a REAL browser in front of the app (and still opens the page with no wmctrl or xdotool).
# Local stand-in Worker and page only. Never Stripe, never a purchase. Run inside xvfb-run.
# Usage: browser-front-linux.sh <app launcher> <out-dir> <seed.json> <mode: tools|notools>
set -uo pipefail
APP=$(readlink -f "$1"); OUT=$2; SEED=$3; MODE=$4
mkdir -p "$OUT"; : > "$OUT/results.txt"
note() { echo "$*" | tee -a "$OUT/results.txt"; }
HERE=$(cd "$(dirname "$0")" && pwd)
openbox >/dev/null 2>&1 & sleep 2
PORT=8099; python3 "$HERE/fake-worker.py" $PORT & SRV=$!
sleep 1
if [ "$MODE" = notools ]; then sudo mv /usr/bin/xdotool /usr/bin/xdotool.off; sudo mv /usr/bin/wmctrl /usr/bin/wmctrl.off; note "wmctrl and xdotool taken off the PATH"; fi
note "wmctrl: $(command -v wmctrl || echo none), xdotool: $(command -v xdotool || echo none)"
DATA="${RUNNER_TEMP:-/tmp}/ktd-front-$MODE"; rm -rf "$DATA"; mkdir -p "$DATA/.local/share/KeepTheDiff"; cp "$SEED" "$DATA/.local/share/KeepTheDiff/state.json"
BR=$(command -v firefox || command -v google-chrome-stable || command -v google-chrome || echo none); note "browser: $BR"
export BROWSER="$BR --no-first-run --no-default-browser-check %s"
mkdir -p "$DATA/.config/google-chrome"; : > "$DATA/.config/google-chrome/First Run"
# xdg-open uses the default web browser setting before $BROWSER: make a launcher for the browser in the test's own home and make it the default there.
mkdir -p "$DATA/.local/share/applications"
printf '[Desktop Entry]\nType=Application\nName=Test browser\nExec=%s %%u\nMimeType=x-scheme-handler/http;x-scheme-handler/https;text/html;\nNoDisplay=true\n' "$BR" > "$DATA/.local/share/applications/ktd-test-browser.desktop"
for m in x-scheme-handler/http x-scheme-handler/https text/html; do HOME="$DATA" xdg-mime default ktd-test-browser.desktop "$m"; done
export BROWSER="$BR %s"
note "default for http now: $(HOME="$DATA" xdg-mime query default x-scheme-handler/http 2>&1)"
# Tracing wrappers in front of PATH: every call the app makes is logged with the time, then passed to the real tool.
WRAP="$DATA/wrap"; mkdir -p "$WRAP"
for t in xdg-open wmctrl xdotool; do R=$(command -v $t || true); [ -z "$R" ] && R=/usr/bin/$t.off; [ -e "$R" ] || continue
  printf '#!/bin/sh\necho "$(date +%%T.%%N) %s $*" >> "%s/trace.log"\nTMP=$(mktemp); "%s" "$@" > "$TMP" 2>&1 < /dev/null; RC=$?\nhead -12 "$TMP" | sed "s/^/    /" >> "%s/trace.log"\ncat "$TMP"; rm -f "$TMP"\nexit $RC\n' "$t" "$OUT" "$R" "$OUT" > "$WRAP/$t"; chmod +x "$WRAP/$t"; done
[ "$MODE" = notools ] && rm -f "$WRAP/wmctrl" "$WRAP/xdotool"
env PATH="$WRAP:$PATH" HOME="$DATA" XDG_DATA_HOME="$DATA/.local/share" LIBGL_ALWAYS_SOFTWARE=1 JAVA_TOOL_OPTIONS="-Dkeepthediff.server=http://127.0.0.1:$PORT" \
  KTD_CHECKOUT_AUTOSAVE=1 KTD_CHECKOUT_SIM=stall,fast KTD_CHECKOUT_BROWSER_REAL_URL="http://127.0.0.1:$PORT/page" KTD_OPEN_UPGRADE_AFTER=8 KTD_CHECKOUT_REOPEN_AFTER=24 \
  "$APP" --screen=goals --size=1100x940 > "$OUT/app.log" 2>&1 &
APID=$!
active_title() { local id; id=$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null | awk '{print $NF}'); xprop -id "$id" _NET_WM_NAME WM_NAME 2>/dev/null | head -1 | sed 's/^[^=]*= *//'; }
all_titles() { for id in $(xprop -root _NET_CLIENT_LIST 2>/dev/null | sed 's/.*# //; s/,//g'); do xprop -id "$id" _NET_WM_NAME 2>/dev/null | sed 's/^[^=]*= *//'; done | tr '\n' '|'; }
for _ in $(seq 1 180); do xprop -root _NET_CLIENT_LIST 2>/dev/null | grep -q . && all_titles | grep -q "Keep the Diff" && break; sleep 0.5; done
note "app window up"
FRONT=no
for s in $(seq 0 150); do
  T=$(active_title); [ $((s%3)) -eq 0 ] && { echo "t+$s wmctrl -lx:"; wmctrl -lx 2>&1 | sed 's/^/    /'; } >> "$OUT/windows.log"; note "t+$(printf %02d $s)s active: $T | all: $(all_titles)"
  import -window root "$OUT/frame-$(printf %02d $s).png"
  case "$T" in *"KTD Proof Page"*) [ $FRONT = no ] && note "BROWSER IN FRONT at t+$s s"; FRONT=yes;; esac
  if [ -z "${FIRST:-}" ] && all_titles | grep -q "KTD Proof Page"; then FIRST=$s; note "first open seen at t+$s s"; fi
  if [ -n "${FIRST:-}" ] && [ $s -eq $((FIRST+8)) ]; then note "driver: bringing the app back to the front so the fallback screen with the link is visible"; W=$(command -v wmctrl || echo /usr/bin/wmctrl.off); "$W" -a "Keep the Diff" 2>/dev/null; fi
  if [ -n "${FIRST:-}" ] && [ $s -ge $((FIRST+12)) ]; then case "$T" in *"KTD Proof Page"*) [ "${AGAIN:-}" = 1 ] || note "BROWSER IN FRONT AGAIN after Open the page again at t+$s s"; AGAIN=1;; esac; fi
  sleep 1
done
note "browser came to the front (active window title contained the page title): $FRONT"
note "page opened at all (a window with the page title exists): $(all_titles | grep -q 'KTD Proof Page' && echo yes || echo no)"
pkill -f "$BR" 2>/dev/null; kill $APID $SRV 2>/dev/null
[ "$MODE" = notools ] && { sudo mv /usr/bin/xdotool.off /usr/bin/xdotool; sudo mv /usr/bin/wmctrl.off /usr/bin/wmctrl; }
exit 0
