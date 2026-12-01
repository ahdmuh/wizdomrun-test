#!/usr/bin/env bash
# E1 final matrix: campaign generation under load on the calibrated mock LLM, deployed config and design variants (server)
#   LOADGEN_SSH=giratus MOCK_DELAY_S=.. MOCK_DELAY_PER_QUESTION_S=.. MOCK_DELAY_PER_KCHAR_S=.. scripts/e1_matrix.sh [cells file]
# Each cell line: experiment users campaign_length notes_pdf gunicorn_timeout_s worker_class threads same_filename
# The backend is recreated whenever a cell's gunicorn settings differ from the previous cell's
set -euo pipefail
cd "$(dirname "$0")/.."

CELLS_FILE=${1:-scripts/e1_cells.txt}
E1_REPS=${E1_REPS:-3}
E1_DURATION=${E1_DURATION:-300}
: "${LOADGEN_SSH:?set LOADGEN_SSH to the SSH target of the load machine}"
: "${MOCK_DELAY_S:?set MOCK_DELAY_S from analysis/real_model.py calibration}"
: "${MOCK_DELAY_PER_QUESTION_S:?set MOCK_DELAY_PER_QUESTION_S from the calibration}"
: "${MOCK_DELAY_PER_KCHAR_S:?set MOCK_DELAY_PER_KCHAR_S from the calibration}"
LOADGEN_DIR=${LOADGEN_DIR:-wizdomrun-perf}
COMPOSE="docker compose --env-file .env -f .docker/docker-compose.yml"
LOADGEN_COMPOSE="docker compose --env-file .env -f .docker/loadgen-compose.yml"
BACKEND_URL=${BACKEND_URL:-http://$(sed -n 's/^BIND_ADDR=//p' .env):5000}

# Recreate the backend with the given gunicorn settings and wait until it answers
start_backend()
{
    local timeout_s=$1 worker_class=$2 threads=$3
    GUNICORN_TIMEOUT=$timeout_s GUNICORN_WORKER_CLASS=$worker_class GUNICORN_THREADS=$threads \
        MOCK_DELAY_S=$MOCK_DELAY_S MOCK_DELAY_PER_QUESTION_S=$MOCK_DELAY_PER_QUESTION_S \
        MOCK_DELAY_PER_KCHAR_S=$MOCK_DELAY_PER_KCHAR_S $COMPOSE up -d mockllm backend < /dev/null > /dev/null 2>&1
    for _ in $(seq 1 60); do
        curl -s -o /dev/null --max-time 2 "$BACKEND_URL/" && return 0
        sleep 1
    done
    echo "e1_matrix.sh: backend did not come back" >&2
    return 1
}

# Run one cell on the load machine; the request timeout covers the longest allowed generation plus queueing
run_cell()
{
    local experiment=$1 users=$2 length=$3 notes=$4 timeout_s=$5 same=$6
    local request_timeout=$(( timeout_s > 90 ? timeout_s + 30 : 120 ))
    local out="results/$experiment/$users"
    mkdir -p "$out"
    { echo "server $(uptime)"; ssh -n -o BatchMode=yes "$LOADGEN_SSH" "echo loadgen \$(uptime)"; } > "$out/host_load_start.txt"
    echo "[$(date -u +%FT%TZ)] $experiment users=$users"
    ssh -n -o BatchMode=yes "$LOADGEN_SSH" "cd $LOADGEN_DIR && $LOADGEN_COMPOSE exec -T \
        -e USERS=$users -e CAMPAIGN_LENGTH=$length -e NOTES_PDF=loadgen/notes/$notes -e SEED_USERS=100 \
        -e REQUEST_TIMEOUT=$request_timeout -e STOP_TIMEOUT=$request_timeout -e SAME_FILENAME=$same \
        loadgen scripts/test.sh e1 $experiment $users $E1_REPS $E1_DURATION" | tail -n 4
}

if [ ! -f "$CELLS_FILE" ]; then
    echo "e1_matrix.sh: $CELLS_FILE not found" >&2
    exit 1
fi
scripts/seed.sh 100 | tail -n 1
current=""
while read -r experiment users length notes timeout_s worker_class threads same; do
    [[ -z "$experiment" || "$experiment" == \#* ]] && continue
    if ! [[ "$users" =~ ^[1-9][0-9]*$ && "$timeout_s" =~ ^[1-9][0-9]*$ && "$threads" =~ ^[1-9][0-9]*$ ]]; then
        echo "e1_matrix.sh: bad cell line for $experiment" >&2
        exit 1
    fi
    if [ "$current" != "$timeout_s $worker_class $threads" ]; then
        start_backend "$timeout_s" "$worker_class" "$threads"
        current="$timeout_s $worker_class $threads"
    fi
    run_cell "$experiment" "$users" "$length" "$notes" "$timeout_s" "$same"
done < "$CELLS_FILE"
start_backend 30 sync 1
echo "[$(date -u +%FT%TZ)] e1 matrix done"
