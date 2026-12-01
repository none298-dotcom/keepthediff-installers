#!/usr/bin/env bash
# Diagnosis only: which browser setting makes Stripe's page fail to start under WebKitGTK. Run inside xvfb-run.
set -uo pipefail
HELPER=$(readlink -f "$1"); OUT=$2; mkdir -p "$OUT"
openbox >/dev/null 2>&1 & sleep 2
BASE=https://keepthediff.com
variants=("base:" "ctx:KTD_X_CTX=1" "cookies:KTD_X_COOKIES=1" "ua:KTD_X_UA=1" "sw:KTD_X_SW=1" "all:KTD_X_CTX=1 KTD_X_COOKIES=1 KTD_X_UA=1 KTD_X_SW=1")
for v in "${variants[@]}"; do
  name=${v%%:*}; envs=${v#*:}
  CODE=$(curl -sS -X POST "$BASE/api/link/start" | python3 -c 'import sys,json;print(json.load(sys.stdin)["code"])')
  URL=$(curl -sS -X POST "$BASE/api/checkout" -H 'content-type: application/json' -d "{\"code\":\"$CODE\",\"plan\":\"annual\",\"currency\":\"usd\"}" | python3 -c 'import sys,json;print(json.load(sys.stdin)["url"])')
  echo "::add-mask::$URL"
  rm -f "$OUT/in.fifo"; mkfifo "$OUT/in.fifo"
  env $envs "$HELPER" < "$OUT/in.fifo" > "$OUT/$name.out" 2> "$OUT/$name.err" & HP=$!
  exec 3> "$OUT/in.fifo"
  printf '%s\n' "$URL" "start" >&3
  sleep 22
  import -window root "$OUT/$name.png"
  echo "== $name ($envs): status-0 count $(grep -c 'DEBUG status 0' "$OUT/$name.err"), page: $(grep 'DEBUG page' "$OUT/$name.err")" | tee -a "$OUT/summary.txt"
  grep -E "DEBUG (status [1-9]|resource failed|js error)" "$OUT/$name.err" | sort | uniq -c | head -8 | tee -a "$OUT/summary.txt"
  exec 3>&-
  wait "$HP" 2>/dev/null
done
