#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Technology Innovation Institute (TII)
# SPDX-License-Identifier: Apache-2.0

set -euo pipefail

server="$1"
window="$2"
rate="$3"
loads="$4"
out="$5"
mkdir -p "$out"
echo "$$" >"$out/client.pid"

# The caller starts a separate session so cleanup cannot signal the SSH shell.
# shellcheck disable=SC2329
cleanup() {
  trap '' TERM
  rm -f "$out/client.pid"
  kill -TERM -- "-$$" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

date +%s.%N >"$out/start.time"
pids=()
if [[ ",$loads," == *,iperf,* ]]; then
  iperf3 -c "$server" -t "$window" -i 1 -J >"$out/iperf.json" 2>"$out/iperf.stderr" &
  pids+=("$!")
fi

workers=$(((rate + 24) / 25))
for kind in http tls; do
  if [[ "$kind" == http ]]; then
    [[ ",$loads," == *,short-flows,* ]] || continue
    url="http://$server:8000/flow"
  else
    [[ ",$loads," == *,short-tls-flows,* ]] || continue
    url="https://$server:8443/flow"
  fi
  for ((worker = 0; worker < workers; worker++)); do
    per=$((rate / workers + (worker < rate % workers)))
    (
      set +e
      timeout --foreground "$window" stdbuf -oL curl -skS --noproxy '*' -o /dev/null \
        --connect-timeout 3 --max-time 5 -H 'Connection: close' --rate "$per/s" \
        -w '%{http_code} %{size_download} %{exitcode}\n' "$url?[1-$((per * window))]" \
        2>"$out/$kind-$worker.stderr" |
        awk 'BEGIN { print "time,completed,failed,bytes" }
             { t=systime(); if ($1==200 && $3==0) { ok[t]++; bytes[t]+=$2 } else { failed[t]++ } }
             END { for (t in ok) seen[t]=1; for (t in failed) seen[t]=1;
                   for (t in seen) printf "%d,%d,%d,%.0f\n", t,ok[t],failed[t],bytes[t] }' \
          >"$out/$kind-$worker.csv"
      rc=${PIPESTATUS[0]}
      [[ "$rc" == 0 || "$rc" == 124 ]] || echo "curl worker exited $rc" >>"$out/$kind-$worker.stderr"
    ) &
    pids+=("$!")
  done
done

sleep "$window" &
pids+=("$!")
rc=0
for pid in "${pids[@]}"; do
  wait "$pid" || rc=1
done
date +%s.%N >"$out/end.time"
exit "$rc"
