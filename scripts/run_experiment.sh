#!/usr/bin/env bash
# Run one factor level of an experiment several times and keep the raw data. Run on the load machine.
#   scripts/run_experiment.sh <workload> <experiment> <level> [repetitions] [duration_s]
#     workload    campaign | gameplay   (loadgen/locust_<workload>.py)
#     experiment  folder name under results/, e.g. llm-concurrency
#     level       folder name for this factor level, e.g. 5
#
#   HOST=http://server:5000 USERS=5 scripts/run_experiment.sh campaign llm-concurrency 5 3 300
#
# Environment:
#   HOST          backend URL (required)
#   USERS         concurrent Locust users (default: level)
#   SERVER_SSH    ssh target of the server; when set, container CPU/memory is sampled during each run
#   SERVER_DIR    path of this repository on the server, relative to its home (default wizdomrun-perf)
#   STOP_TIMEOUT  seconds to let in-flight requests finish at the end (default 0; use ~130 for campaign)
#   COOLDOWN_S    pause between repetitions (default 15)
#   Workload settings (CAMPAIGN_LENGTH, NOTES_PDF, SEED_*, ...) are passed through to Locust.
set -euo pipefail
cd "$(dirname "$0")/.."

WORKLOAD=${1:?usage: run_experiment.sh <workload> <experiment> <level> [repetitions] [duration_s]}
EXPERIMENT=${2:?missing experiment name}
LEVEL=${3:?missing level}
REPETITIONS=${4:-3}
DURATION=${5:-300}
: "${HOST:?set HOST to the backend URL, e.g. http://server:5000}"
USERS=${USERS:-$LEVEL}
SERVER_DIR=${SERVER_DIR:-wizdomrun-perf}
LOCUST_FILE="loadgen/locust_$WORKLOAD.py"

if [ ! -f "$LOCUST_FILE" ]; then
    echo "run_experiment.sh: no workload '$WORKLOAD' ($LOCUST_FILE not found)" >&2
    exit 1
fi
# Any HTTP answer (even 404 for /) proves the backend is up; only a connection failure stops the run
if ! curl -sS --max-time 5 -o /dev/null "$HOST/"; then
    echo "run_experiment.sh: backend at $HOST is not reachable" >&2
    exit 1
fi

for (( rep = 1; rep <= REPETITIONS; rep++ )); do
    OUT="results/$EXPERIMENT/$LEVEL/rep$rep"
    mkdir -p "$OUT"
    env | grep -E '^(HOST|USERS|CAMPAIGN_LENGTH|NOTES_PDF|SEED_|SAME_FILENAME|INCLUDE_GLOBAL|THINK_TIME|REQUEST_TIMEOUT)=' \
        | sort > "$OUT/config.txt"
    echo "workload=$WORKLOAD duration_s=$DURATION started=$(date -u +%FT%TZ)" >> "$OUT/config.txt"

    SAMPLER_PID=""
    if [ -n "${SERVER_SSH:-}" ]; then
        ssh -o BatchMode=yes -o UpdateHostKeys=no "$SERVER_SSH" "cd $SERVER_DIR && scripts/sample_stats.sh $DURATION" > "$OUT/resources.csv" &
        SAMPLER_PID=$!
    fi

    echo "[$EXPERIMENT level=$LEVEL rep=$rep/$REPETITIONS] $USERS users for ${DURATION}s"
    RESULT_DIR="$OUT" locust -f "$LOCUST_FILE" --headless --only-summary \
        -u "$USERS" -r "$USERS" -t "${DURATION}s" --stop-timeout "${STOP_TIMEOUT:-0}" \
        --host "$HOST" --csv "$OUT/locust" > "$OUT/locust.log" 2>&1 || true
    tail -n 25 "$OUT/locust.log"

    if [ -n "$SAMPLER_PID" ]; then
        wait "$SAMPLER_PID" || echo "resource sampling over ssh failed; resources.csv may be incomplete" >&2
    fi
    if (( rep < REPETITIONS )); then
        sleep "${COOLDOWN_S:-15}"
    fi
done
