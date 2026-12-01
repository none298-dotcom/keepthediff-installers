#!/usr/bin/env bash
# Diagnosis only: which browser setting makes Stripe's page fail to start under WebKitGTK. Run inside xvfb-run.
set -uo pipefail
HELPER=$(readlink -f "$1"); OUT=$2; mkdir -p "$OUT"
openbox >/dev/null 2>&1 & sleep 2
BASE=https://keepthediff.com
echo "--- runner network, from curl" | tee -a "$OUT/summary.txt"
curl -sS -o /dev/null -w "api.stripe.com GET: %{http_code} http%{http_version} ip %{remote_ip}\n" https://api.stripe.com/v1/ | tee -a "$OUT/summary.txt"
curl -sS -o /dev/null -D - -X OPTIONS https://api.stripe.com/v1/payment_pages/x/init -H 'Origin: https://checkout.stripe.com' -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: content-type' | head -15 | tee -a "$OUT/summary.txt"
ldconfig -p | grep -E "libsoup|glib-networking|libgnutls|libproxy" | head -5 | tee -a "$OUT/summary.txt"; ls /usr/lib/x86_64-linux-gnu/gio/modules 2>&1 | tee -a "$OUT/summary.txt"
sudo apt-get install -y -qq gnutls-bin >/dev/null 2>&1
for h in js.stripe.com api.stripe.com errors.stripe.com; do
  echo "--- openssl chain $h" | tee -a "$OUT/summary.txt"
  timeout 15 openssl s_client -connect "$h:443" -servername "$h" -showcerts </dev/null 2>&1 | grep -E "^ *[0-9] s:|^ *i:|Verification|Verify return|depth" | head -14 | tee -a "$OUT/summary.txt"
  echo "--- gnutls-cli $h" | tee -a "$OUT/summary.txt"
  timeout 15 gnutls-cli "$h" </dev/null 2>&1 | head -45 | grep -v "^$" | cut -c1-200 | tee -a "$OUT/summary.txt"
done
echo "--- ca store" | tee -a "$OUT/summary.txt"; ls /etc/ssl/certs | wc -l | tee -a "$OUT/summary.txt"; dpkg -l ca-certificates | tail -1 | tee -a "$OUT/summary.txt"
variants=("base:")
for v in "${variants[@]}"; do
  name=${v%%:*}; envs=${v#*:}
  CODE=$(curl -sS -X POST "$BASE/api/link/start" | python3 -c 'import sys,json;print(json.load(sys.stdin)["code"])')
  URL=$(curl -sS -X POST "$BASE/api/checkout" -H 'content-type: application/json' -d "{\"code\":\"$CODE\",\"plan\":\"annual\",\"currency\":\"usd\"}" | python3 -c 'import sys,json;print(json.load(sys.stdin)["url"])')
  echo "::add-mask::$URL"
  rm -f "$OUT/in.fifo"; mkfifo "$OUT/in.fifo"
  env $envs "$HELPER" < "$OUT/in.fifo" > "$OUT/$name.out" 2> "$OUT/$name.err" & HP=$!
  exec 3> "$OUT/in.fifo"
  printf '%s\n' "$URL" "start" >&3
  sleep 24
  import -window root "$OUT/$name.png"
  echo "== $name ($envs): status-0 count $(grep -c 'DEBUG status 0' "$OUT/$name.err"), page: $(grep 'DEBUG page' "$OUT/$name.err")" | tee -a "$OUT/summary.txt"
  grep -E "DEBUG (status [1-9]|resource failed|js error)" "$OUT/$name.err" | sort | uniq -c | head -8 | tee -a "$OUT/summary.txt"
  exec 3>&-
  wait "$HP" 2>/dev/null
done
