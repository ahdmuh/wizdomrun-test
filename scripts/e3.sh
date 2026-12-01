#!/usr/bin/env bash
# E3: generate campaigns on Claude Haiku 5.5, one at a time, and time each upload (control laptop)
#   HOST=... SERVER_SSH=... scripts/e3.sh
# Default plan (final): every length x notes file x repetition at each time limit, run order shuffled per rep
#   E3_LENGTHS="quest odyssey saga" E3_NOTES="notes_1p.pdf notes_10p.pdf notes_50p.pdf lecture_transformer_83p.pdf"
#   E3_TIMEOUTS="300 30" E3_REPS=3 E3_OUT=results/real-model-final/campaigns.csv
# E3_PLAN=midterm reruns the 4 midterm requests into results/real-model/campaigns.csv
# Reads ANTH_KEY from .env, copies it to the server only for these runs, and removes it on exit
set -euo pipefail
cd "$(dirname "$0")/.."

: "${HOST:?set HOST to the backend URL, e.g. http://server:5000}"
: "${SERVER_SSH:?set SERVER_SSH to the SSH target of the server}"
SERVER_DIR=${SERVER_DIR:-wizdomrun-perf}
E3_PLAN=${E3_PLAN:-final}
if [ "$E3_PLAN" = "midterm" ]; then
    OUT=results/real-model/campaigns.csv
else
    OUT=${E3_OUT:-results/real-model-final/campaigns.csv}
fi
E3_LENGTHS=${E3_LENGTHS:-quest odyssey saga}
E3_NOTES=${E3_NOTES:-notes_1p.pdf notes_10p.pdf notes_50p.pdf lecture_transformer_83p.pdf}
E3_TIMEOUTS=${E3_TIMEOUTS:-300 30}
E3_REPS=${E3_REPS:-3}
# Hard cap on real-model campaigns per invocation (3 API calls each); the run stops before exceeding it
E3_MAX_CAMPAIGNS=${E3_MAX_CAMPAIGNS:-39}
CAMPAIGNS_SENT=0
COMPOSE="docker compose --env-file .env -f .docker/docker-compose.yml"

if ! grep -q '^ANTH_KEY=.' .env 2>/dev/null; then
    echo "e3.sh: set ANTH_KEY in .env" >&2
    exit 1
fi
mkdir -p "$(dirname "$OUT")"
HEADER="label,campaign_length,notes,gunicorn_timeout_s,http_status,total_s,questions_stored,upload_bytes,rep,started_utc"
# Append to an existing file so an interrupted plan can be resumed with a narrower E3_* selection
if [ ! -s "$OUT" ] || [ "$E3_PLAN" = "midterm" ]; then
    echo "$HEADER" > "$OUT"
fi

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
    echo "e3.sh: backend did not come back" >&2
    return 1
}

# Create one campaign, upload its notes, and record the status, time, and questions stored
run_campaign()
{
    local label=$1 length=$2 notes=$3 timeout_s=$4 rep=${5:-1}
    local cid result questions status total upload started
    if (( CAMPAIGNS_SENT >= E3_MAX_CAMPAIGNS )); then
        echo "e3.sh: reached E3_MAX_CAMPAIGNS=$E3_MAX_CAMPAIGNS, stopping before $label" >&2
        exit 2
    fi
    CAMPAIGNS_SENT=$(( CAMPAIGNS_SENT + 1 ))
    started=$(date -u +%FT%TZ)
    cid=$(curl -s -H "X-Test-User: u1" -H "Content-Type: application/json" \
        -d "{\"userID\":\"u1\",\"title\":\"real-$label-$RANDOM$RANDOM\",\"campaignLength\":\"$length\",\"currLevel\":1}" \
        "$HOST/campaigns/create" | python3 -c 'import sys, json; print(json.load(sys.stdin)["campaignID"])')
    result=$(curl -s -o /dev/null --max-time 330 -w '%{http_code},%{time_total},%{size_upload}' -H "X-Test-User: u1" \
        -F "file=@loadgen/notes/$notes;filename=real-$RANDOM.pdf" -F "campaignID=$cid" "$HOST/questions/create" || echo "000,0,0")
    questions=$(curl -s -H "X-Test-User: u1" "$HOST/questions/$cid" | python3 -c 'import sys, json; print(len(json.load(sys.stdin)))')
    IFS=, read -r status total upload <<< "$result"
    echo "$label,$length,$notes,$timeout_s,$status,$total,$questions,$upload,$rep,$started" >> "$OUT"
    echo "$label: HTTP $status in ${total}s, $questions questions stored"
}

# The key travels over SSH stdin, never on a command line
sed -n 's/^ANTH_KEY=//p' .env | sed "s/^[\"']//; s/[\"']$//" | ssh -o BatchMode=yes "$SERVER_SSH" \
    "read -r KEY; cd $SERVER_DIR; grep -v '^ANTHROPIC_API_KEY=' .env > .env.new; \
     printf 'ANTHROPIC_API_KEY=%s\n' \"\$KEY\" >> .env.new; mv .env.new .env; chmod 600 .env"

if [ "$E3_PLAN" = "midterm" ]; then
    start_backend 30
    run_campaign deck-shipped quest lecture_transformer_83p.pdf 30
    start_backend 300
    run_campaign quest-calibration quest notes_1p.pdf 300
    run_campaign odyssey-calibration odyssey notes_1p.pdf 300
    run_campaign saga-calibration saga notes_1p.pdf 300
    exit 0
fi

planned=$(( $(wc -w <<< "$E3_LENGTHS") * $(wc -w <<< "$E3_NOTES") * $(wc -w <<< "$E3_TIMEOUTS") * E3_REPS ))
if (( planned > E3_MAX_CAMPAIGNS )); then
    echo "e3.sh: plan needs $planned campaigns but E3_MAX_CAMPAIGNS=$E3_MAX_CAMPAIGNS; narrow the plan or raise the cap" >&2
    exit 1
fi
echo "e3.sh: $planned real-model campaigns planned ($(( planned * 3 )) API calls)"
for notes in $E3_NOTES; do
    [ -f "loadgen/notes/$notes" ] || { echo "e3.sh: loadgen/notes/$notes not found; run loadgen/notes.py" >&2; exit 1; }
done
for timeout_s in $E3_TIMEOUTS; do
    start_backend "$timeout_s"
    for (( rep = 1; rep <= E3_REPS; rep++ )); do
        # Shuffle the cells within each repetition so API speed drift over time is not confounded with a factor
        cells=$(for length in $E3_LENGTHS; do for notes in $E3_NOTES; do echo "$length $notes"; done; done \
            | python3 -c 'import random, sys; lines = sys.stdin.read().splitlines(); random.shuffle(lines); print("\n".join(lines))')
        while read -r length notes; do
            run_campaign "$length-${notes%.pdf}-t$timeout_s-r$rep" "$length" "$notes" "$timeout_s" "$rep"
        done <<< "$cells"
    done
done
