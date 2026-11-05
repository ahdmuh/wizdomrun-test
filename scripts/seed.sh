#!/usr/bin/env bash
# Reset and seed the database at one scale (server)
#   scripts/seed.sh <campaigns> [users] [questions_per_campaign]
set -euo pipefail
cd "$(dirname "$0")/.."

CAMPAIGNS=${1:?usage: seed.sh <campaigns> [users] [questions_per_campaign]}
USERS=${2:-$(( CAMPAIGNS < 1000 ? CAMPAIGNS : 1000 ))}
QUESTIONS=${3:-15}

for value in "$CAMPAIGNS" "$USERS" "$QUESTIONS"; do
    if ! [[ "$value" =~ ^[1-9][0-9]*$ ]]; then
        echo "seed.sh: '$value' is not a positive integer" >&2
        exit 1
    fi
done

run_psql()
{
    docker compose -f .docker/docker-compose.yml exec -T db psql -U wizdom -d wizdom -v ON_ERROR_STOP=1 "$@"
}

echo "resetting tables"
run_psql -c 'TRUNCATE answers, questions, achievements, player_spells, player_stats, campaign, player_character, users RESTART IDENTITY CASCADE;'

echo "seeding campaigns=$CAMPAIGNS users=$USERS questions_per_campaign=$QUESTIONS"
run_psql -v users="$USERS" -v campaigns="$CAMPAIGNS" -v q="$QUESTIONS" < scripts/sql/seed.sql

# Query stats cover only this scale
run_psql -c 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements;' -c 'SELECT pg_stat_statements_reset();' > /dev/null
echo "done. Locust needs: SEED_CAMPAIGNS=$CAMPAIGNS SEED_USERS=$USERS SEED_Q=$QUESTIONS"
