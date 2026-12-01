#!/usr/bin/env bash
# Runs ktd-checkout (the in-app payment window) against a REAL hosted Stripe Checkout page, on a virtual screen with a window
# manager, and photographs it. Nothing is typed into the page and nothing is paid: the session is created UNPAID by the app's own
# public calls (link start, then checkout) against the deployed server, exactly as the app does.
# Run inside xvfb-run. Usage: checkout-window-linux.sh <ktd-checkout> <out-dir> [load-seconds]
set -uo pipefail
HELPER=$(readlink -f "$1"); OUT=$2; LOAD=${3:-14}
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"; : > "$OUT/results.txt"
note() { echo "$*" | tee -a "$OUT/results.txt"; }
fail() { note "FAIL: $*"; exit 1; }

openbox >/dev/null 2>&1 & sleep 2

shot() {  # <name> [xid of the payment window]
  import -window root "$OUT/$1-screen.png"
  if [ -n "${2:-}" ]; then
    read -r X Y W H _ < <(frame "$2")
    convert "$OUT/$1-screen.png" -crop "${W}x${H}+${X}+${Y}" +repage "$OUT/$1-window.png"
    note "$1 : window frame $X,$Y ${W}x${H}"
  fi
}
frame() {  # <xid> -> x y w h top of the OUTER frame (title bar included), as AWT would report a Frame, and the title bar's height
  local geo ext
  geo=$(xwininfo -id "$1" | awk '/Absolute upper-left X/{x=$4} /Absolute upper-left Y/{y=$4} /Width:/{w=$2} /Height:/{h=$2} END{print x, y, w, h}')
  ext=$(xprop -id "$1" _NET_FRAME_EXTENTS 2>/dev/null | sed 's/.*= //' | tr -d ',')   # left right top bottom
  [ -n "$ext" ] || ext="0 0 0 0"
  echo "$geo $ext" | awk '{print $1-$5, $2-$7, $3+$5+$6, $4+$7+$8, $7}'
}
wait_for() {  # <file> <pattern> <seconds>
  for _ in $(seq 1 $(( $3 * 5 ))); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.2; done; return 1
}

# 1. Refusals: nothing may be shown for an address that is not Stripe's or ours.
for bad in "https://evil.example.com/pay" "http://checkout.stripe.com/x" "https://checkout.stripe.com.evil.com/x" "https://user@checkout.stripe.com/x"; do
  said=$(printf '%s\nstart\n' "$bad" | "$HELPER"); code=$?
  note "refusal: $bad -> exit $code, said '$said'"
  [ "$code" = 11 ] || fail "a refused address must exit 11, got $code"
done

# 2. A real session, created unpaid.
BASE=https://keepthediff.com
CODE=$(curl -sS -X POST "$BASE/api/link/start" | python3 -c 'import sys,json;print(json.load(sys.stdin)["code"])')
URL=$(curl -sS -X POST "$BASE/api/checkout" -H 'content-type: application/json' -d "{\"code\":\"$CODE\",\"plan\":\"annual\",\"currency\":\"usd\"}" | python3 -c 'import sys,json;print(json.load(sys.stdin)["url"])')
[ -n "$URL" ] || fail "no Checkout address came back"
echo "::add-mask::$URL"
note "session host: $(echo "$URL" | awk -F/ '{print $3}'), length ${#URL}"

# 3. A stand-in for the app window, so the placement rule has something to sit inside (the real app is not run here).
python3 "$HERE/standin-window.py" & STANDIN=$!
sleep 4
SID=$(xdotool search --name "stand-in window" | head -1)
[ -n "$SID" ] || fail "the stand-in window did not appear"
read -r PX PY PW PH PT < <(frame "$SID"); note "stand-in app window: $PX,$PY ${PW}x${PH}, title bar $PT"
shot 00-standin "$SID"

# 4. The payment window over it.
rm -f "$OUT/in.fifo"; mkfifo "$OUT/in.fifo"
: > "$OUT/out.txt"
"$HELPER" --parent "$PX,$PY,$PW,$PH,$PT" < "$OUT/in.fifo" > "$OUT/out.txt" 2> "$OUT/err.txt" & HP=$!
exec 3> "$OUT/in.fifo"
printf '%s\n' "$URL" "title=Keep the Diff" "close=Close" "note=Payment by Stripe" "start" >&3
wait_for "$OUT/out.txt" READY 60 || { cat "$OUT/err.txt" | head -20; fail "the window never said READY"; }
XID=$(awk '/^READY/{print $2}' "$OUT/out.txt")
note "READY, window id $XID"
sleep "$LOAD"
shot 01-over-app "$XID"
read -r WX WY WW WH _ < <(frame "$XID")
if [ "$WX" -ge "$PX" ] && [ "$WY" -ge "$PY" ] && [ $((WX+WW)) -le $((PX+PW)) ] && [ $((WY+WH)) -le $((PY+PH)) ]; then note "payment window inside the app window: True"; else note "payment window inside the app window: False"; fi

# 5. The app window moves and shrinks; the payment window follows (the app sends these lines every 400 ms).
xdotool windowsize "$SID" 1000 760; xdotool windowmove "$SID" 240 120; sleep 1
read -r PX PY PW PH PT < <(frame "$SID"); printf 'parent=%s,%s,%s,%s,%s\n' "$PX" "$PY" "$PW" "$PH" "$PT" >&3; sleep 3
shot 02-after-move-resize "$XID"

# 6. A small app window: the payment window never goes under 420 tall or 380 wide.
xdotool windowsize "$SID" 640 520; xdotool windowmove "$SID" 300 200; sleep 1
read -r PX PY PW PH PT < <(frame "$SID"); printf 'parent=%s,%s,%s,%s,%s\n' "$PX" "$PY" "$PW" "$PH" "$PT" >&3; sleep 3
shot 03-small-app-window "$XID"

# 7. Closing is never a failure: exit 0 and CLOSED.
wmctrl -i -c "$XID"
wait "$HP"; code=$?
note "closed by the title bar X: said '$(grep -c '^CLOSED' "$OUT/out.txt") CLOSED line(s)', exit $code"
[ "$code" = 0 ] && grep -q '^CLOSED' "$OUT/out.txt" || fail "closing must say CLOSED and exit 0"
exec 3>&-

# 8. Centered with no app behind it, and ended by the app going away (standard input closes).
rm -f "$OUT/in.fifo"; mkfifo "$OUT/in.fifo"; : > "$OUT/out2.txt"
"$HELPER" < "$OUT/in.fifo" > "$OUT/out2.txt" 2> "$OUT/err2.txt" & HP=$!
exec 4> "$OUT/in.fifo"
printf '%s\n' "$URL" "start" >&4
wait_for "$OUT/out2.txt" READY 60 || fail "no READY without an app"
XID=$(awk '/^READY/{print $2}' "$OUT/out2.txt"); sleep 10
shot 04-no-app-centered "$XID"
exec 4>&-
wait "$HP"; note "app pipe closed: exit $?"

kill "$STANDIN" 2>/dev/null
{ echo "--- helper stdout (first run)"; head -60 "$OUT/out.txt"; echo "--- helper stderr (first run)"; grep -v AT-SPI "$OUT/err.txt" | head -80; } >> "$OUT/results.txt"
note done
