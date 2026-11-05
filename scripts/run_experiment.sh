#!/usr/bin/env bash
# Run one factor level several times and keep the raw data (load machine)
#   HOST=... USERS=5 scripts/run_experiment.sh campaign|gameplay <experiment> <level> [reps] [seconds]
# Optional: SERVER_SSH (samples server CPU/memory), SERVER_DIR, STOP_TIMEOUT, COOLDOWN_S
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
# Let in-flight campaign generations finish so they are counted
if [ "$WORKLOAD" = "campaign" ]; then
    STOP_TIMEOUT=${STOP_TIMEOUT:-60}
fi

if [ ! -f "$LOCUST_FILE" ]; then
    echo "run_experiment.sh: no workload '$WORKLOAD' ($LOCUST_FILE not found)" >&2
    exit 1
fi
# Any HTTP response means the backend is up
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
