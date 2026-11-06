#!/usr/bin/env bash
# Print container CPU and memory as CSV, about every 3 s (server)
#   scripts/sample_stats.sh <seconds> > resources.csv
set -euo pipefail

DURATION=${1:?usage: sample_stats.sh <seconds>}
if ! [[ "$DURATION" =~ ^[1-9][0-9]*$ ]]; then
    echo "sample_stats.sh: '$DURATION' is not a positive number of seconds" >&2
    exit 1
fi

echo "timestamp,container,cpu_percent,mem_usage,mem_percent"

END=$(( $(date +%s) + DURATION ))
while [ "$(date +%s)" -lt "$END" ]; do
    NOW=$(date +%s)
    docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}},{{.MemPerc}}' \
        | sed "s|^|$NOW,|; s|%||g"
    sleep 1
done
