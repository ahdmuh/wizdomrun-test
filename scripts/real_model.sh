#!/usr/bin/env bash
# E3: generate 4 campaigns on Claude Haiku 5.5, one at a time, and time each upload (control laptop)
#   HOST=... SERVER_SSH=... scripts/real_model.sh
# Reads ANTH_KEY from .env, copies it to the server only for these runs, and removes it on exit
set -euo pipefail
cd "$(dirname "$0")/.."

: "${HOST:?set HOST to the backend URL, e.g. http://server:5000}"
: "${SERVER_SSH:?set SERVER_SSH to the SSH target of the server}"
SERVER_DIR=${SERVER_DIR:-wizdomrun-perf}
OUT=results/real-model/campaigns.csv
COMPOSE="docker compose --env-file .env -f .docker/docker-compose.yml"

if ! grep -q '^ANTH_KEY=.' .env 2>/dev/null; then
    echo "real_model.sh: set ANTH_KEY in .env" >&2
    exit 1
fi
mkdir -p "$(dirname "$OUT")"
echo "label,campaign_length,notes,gunicorn_timeout_s,http_status,total_s,questions_stored,upload_bytes" > "$OUT"

# Remove the key from the server and restart the backend on the mock LLM
remove_key()
{
    ssh -o BatchMode=yes "$SERVER_SSH" "cd $SERVER_DIR && sed -i '/^ANTHROPIC_API_KEY=/d' .env && $COMPOSE up -d backend > /dev/null 2>&1"
}
trap remove_key EXIT

# Restart the backend on Claude Haiku 5.5 with the given gunicorn timeout and wait until it answers
start_backend()
{
    local timeout_s=$1
    ssh -o BatchMode=yes "$SERVER_SSH" "cd $SERVER_DIR && LLM_PROVIDER=anthropic LLM_MODEL=claude-haiku-5-5 \
        GUNICORN_TIMEOUT=$timeout_s $COMPOSE up -d backend > /dev/null 2>&1"
    for _ in $(seq 1 30); do
        curl -s -o /dev/null --max-time 2 "$HOST/" && return 0
        sleep 1
    done
    echo "real_model.sh: backend did not come back" >&2
    return 1
}

# Create one campaign, upload its notes, and record the status, time, and questions stored
run_campaign()
{
    local label=$1 length=$2 notes=$3 timeout_s=$4
    local cid result questions status total upload
    cid=$(curl -s -H "X-Test-User: u1" -H "Content-Type: application/json" \
        -d "{\"userID\":\"u1\",\"title\":\"real-$label-$RANDOM$RANDOM\",\"campaignLength\":\"$length\",\"currLevel\":1}" \
        "$HOST/campaigns/create" | python3 -c 'import sys, json; print(json.load(sys.stdin)["campaignID"])')
    result=$(curl -s -o /dev/null --max-time 330 -w '%{http_code},%{time_total},%{size_upload}' -H "X-Test-User: u1" \
        -F "file=@loadgen/notes/$notes;filename=real-$RANDOM.pdf" -F "campaignID=$cid" "$HOST/questions/create" || echo "000,0,0")
    questions=$(curl -s -H "X-Test-User: u1" "$HOST/questions/$cid" | python3 -c 'import sys, json; print(len(json.load(sys.stdin)))')
    IFS=, read -r status total upload <<< "$result"
    echo "$label,$length,$notes,$timeout_s,$status,$total,$questions,$upload" >> "$OUT"
    echo "$label: HTTP $status in ${total}s, $questions questions stored"
}

# The key travels over SSH stdin, never on a command line
sed -n 's/^ANTH_KEY=//p' .env | sed "s/^[\"']//; s/[\"']$//" | ssh -o BatchMode=yes "$SERVER_SSH" \
    "read -r KEY; cd $SERVER_DIR; grep -v '^ANTHROPIC_API_KEY=' .env > .env.new; \
     printf 'ANTHROPIC_API_KEY=%s\n' \"\$KEY\" >> .env.new; mv .env.new .env; chmod 600 .env"

start_backend 30
run_campaign deck-shipped quest lecture_transformer_83p.pdf 30
start_backend 300
run_campaign quest-calibration quest notes_1p.pdf 300
run_campaign odyssey-calibration odyssey notes_1p.pdf 300
run_campaign saga-calibration saga notes_1p.pdf 300
