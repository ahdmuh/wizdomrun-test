#!/usr/bin/env bash
# E2 final matrix: every database scale x player count, without and with foreign key indexes (server)
#   LOADGEN_SSH=giratus scripts/e2_matrix.sh [scales] [players]
#   scales: campaigns:users pairs, default "100:100 10000:1000 1000000:100000" (10 campaigns per user above 100)
#   players: default "10 100 500"; E2_INDEX_SCALES (default "10000 1000000") also run as e2-<scale>-fk
# Resume: E2_SKIP_SEED=1 keeps the loaded database, E2_PLAIN_PLAYERS sets the player counts of the unindexed variant
# Locust runs on the load machine; query stats, plans and host load are saved here under results/
set -euo pipefail
cd "$(dirname "$0")/.."

SCALES=${1:-100:100 10000:1000 1000000:100000}
PLAYERS=${2:-10 100 500}
E2_INDEX_SCALES=${E2_INDEX_SCALES:-10000 1000000}
E2_REPS=${E2_REPS:-3}
E2_DURATION=${E2_DURATION:-180}
E2_PREFIX=${E2_PREFIX:-e2}
: "${LOADGEN_SSH:?set LOADGEN_SSH to the SSH target of the load machine}"
LOADGEN_DIR=${LOADGEN_DIR:-wizdomrun-perf}
LOADGEN_COMPOSE="docker compose --env-file .env -f .docker/loadgen-compose.yml"
E2_SKIP_SEED=${E2_SKIP_SEED:-0}
E2_PLAIN_PLAYERS=${E2_PLAIN_PLAYERS-$PLAYERS}
BACKEND_URL=${BACKEND_URL:-http://$(sed -n 's/^BIND_ADDR=//p' .env):5000}

run_psql()
{
    docker compose -f .docker/docker-compose.yml exec -T db psql -U wizdom -d wizdom -v ON_ERROR_STOP=1 "$@"
}

# Label a scale for folder names: 100, 10k, 1m
scale_label()
{
    local campaigns=$1
    if (( campaigns >= 1000000 )); then
        echo "$(( campaigns / 1000000 ))m"
    elif (( campaigns >= 1000 )); then
        echo "$(( campaigns / 1000 ))k"
    else
        echo "$campaigns"
    fi
}

# Save table sizes, indexes and the plans of the foreign key lookups for the current database
save_database_state()
{
    local out=$1
    mkdir -p "$(dirname "$out")"
    run_psql -c "SELECT now() AS captured_at;" \
        -c "SELECT (SELECT count(*) FROM users) AS users, (SELECT count(*) FROM campaign) AS campaigns,
                   (SELECT count(*) FROM questions) AS questions, (SELECT count(*) FROM answers) AS answers;" \
        -c "SELECT pg_size_pretty(pg_database_size('wizdom')) AS database_size;" \
        -c "SELECT tablename, indexname FROM pg_indexes WHERE schemaname = 'public' ORDER BY 1, 2;" \
        -c "EXPLAIN SELECT * FROM answers WHERE \"questionID\" = 12345;" \
        -c "EXPLAIN SELECT * FROM questions WHERE \"campaignID\" = 777;" \
        -c "EXPLAIN SELECT * FROM campaign WHERE \"userID\" = 'u77';" > "$out"
}

# Wait up to 5 minutes for the backend to answer, so requests still queued from the previous cell can drain
wait_backend()
{
    for _ in $(seq 1 60); do
        curl -s -o /dev/null --max-time 5 "$BACKEND_URL/" && return 0
        sleep 5
    done
    echo "e2_matrix.sh: backend at $BACKEND_URL did not answer for 5 minutes" >&2
    return 1
}

# Run one cell on the load machine, then save this cell's query stats and host load next to its results
run_cell()
{
    local experiment=$1 campaigns=$2 users=$3 players=$4
    local out="results/$experiment/$players"
    mkdir -p "$out"
    wait_backend
    run_psql -qc "SELECT pg_stat_statements_reset();" > /dev/null
    { echo "server $(uptime)"; ssh -o BatchMode=yes "$LOADGEN_SSH" "echo loadgen \$(uptime)"; } > "$out/host_load_start.txt"
    echo "[$(date -u +%FT%TZ)] $experiment players=$players"
    ssh -o BatchMode=yes "$LOADGEN_SSH" "cd $LOADGEN_DIR && $LOADGEN_COMPOSE exec -T \
        -e SEED_CAMPAIGNS=$campaigns -e SEED_USERS=$users -e SEED_Q=15 -e USERS=$players \
        loadgen scripts/test.sh e2 $experiment $players $E2_REPS $E2_DURATION" | tail -n 4
    run_psql -c "COPY (SELECT calls, round(mean_exec_time::numeric, 3) AS mean_exec_ms,
                       round(total_exec_time::numeric, 1) AS total_exec_ms, rows, query
                       FROM pg_stat_statements ORDER BY total_exec_time DESC LIMIT 25) TO STDOUT WITH CSV HEADER" \
        > "$out/pg_stat_statements.csv"
}

# Seed one scale and run every player count, then the indexed variant if this scale is listed
run_scale()
{
    local campaigns=$1 users=$2 label players
    label=$(scale_label "$campaigns")
    run_psql -q < scripts/sql/drop_fk_indexes.sql > /dev/null
    if [ "$E2_SKIP_SEED" != "1" ]; then
        echo "[$(date -u +%FT%TZ)] seeding $campaigns campaigns, $users users"
        scripts/seed.sh "$campaigns" "$users" 15 | tail -n 6
        save_database_state "results/$E2_PREFIX-$label/database.txt"
    fi
    for players in $E2_PLAIN_PLAYERS; do
        run_cell "$E2_PREFIX-$label" "$campaigns" "$users" "$players"
    done
    if [[ " $E2_INDEX_SCALES " == *" $campaigns "* ]]; then
        run_psql -q < scripts/sql/add_fk_indexes.sql > /dev/null
        save_database_state "results/$E2_PREFIX-$label-fk/database.txt"
        for players in $PLAYERS; do
            run_cell "$E2_PREFIX-$label-fk" "$campaigns" "$users" "$players"
        done
        run_psql -q < scripts/sql/drop_fk_indexes.sql > /dev/null
    fi
}

for pair in $SCALES; do
    if ! [[ "$pair" =~ ^[1-9][0-9]*:[1-9][0-9]*$ ]]; then
        echo "e2_matrix.sh: '$pair' is not campaigns:users" >&2
        exit 1
    fi
done
for pair in $SCALES; do
    run_scale "${pair%%:*}" "${pair##*:}"
done
echo "[$(date -u +%FT%TZ)] e2 matrix done"
