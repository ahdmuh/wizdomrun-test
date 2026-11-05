#!/usr/bin/env bash
# Remove everything the test harness put on the server and the load machine. Run from a machine
# that can ssh to both (the SSH aliases default to server and loadgen).
#   scripts/cleanup.sh                     remove containers, images, volumes, the repo copies and the sampler key
#   scripts/cleanup.sh --uninstall-docker  also purge Docker Engine and its apt repository from both machines
#   scripts/cleanup.sh --yes               skip the confirmation prompt
#
set -euo pipefail

SERVER=${SERVER_SSH_ALIAS:-server}
LOAD=${LOAD_SSH_ALIAS:-loadgen}
REMOTE_DIR=wizdomrun-perf
KEY_COMMENT=wizdomrun-perf-sampler
UNINSTALL_DOCKER=0
ASSUME_YES=0

for arg in "$@"; do
    case "$arg" in
        --uninstall-docker) UNINSTALL_DOCKER=1 ;;
        --yes) ASSUME_YES=1 ;;
        *) echo "cleanup.sh: unknown option '$arg'" >&2; exit 1 ;;
    esac
done

clean_server()
{
    ssh -o BatchMode=yes "$SERVER" "set -e
        if [ -d $REMOTE_DIR ]; then
            cd $REMOTE_DIR
            docker compose --env-file .env -f .docker/docker-compose.yml down --volumes --rmi all --remove-orphans 2>/dev/null \
                || docker compose -f .docker/docker-compose.yml down --volumes --rmi all --remove-orphans
            cd ~
            rm -rf $REMOTE_DIR
        fi
        docker image rm postgres:16 python:3.12-slim 2>/dev/null || true
        if [ -f ~/.ssh/authorized_keys ]; then
            sed -i '/$KEY_COMMENT/d' ~/.ssh/authorized_keys
        fi
        echo \"$SERVER: stack, data, repo copy and sampler key entry removed\""
}

clean_load_machine()
{
    ssh -o BatchMode=yes "$LOAD" "set -e
        if [ -d $REMOTE_DIR ]; then
            cd $REMOTE_DIR
            docker compose -f .docker/loadgen-compose.yml down --rmi all --remove-orphans
            cd ~
            rm -rf $REMOTE_DIR
        fi
        docker image rm python:3.12-slim 2>/dev/null || true
        rm -f ~/.ssh/wizdomrun_sampler ~/.ssh/wizdomrun_sampler.pub ~/.ssh/wizdomrun_sampler_known_hosts
        echo \"$LOAD: load generator, results copy and sampler key removed\""
}

uninstall_docker()
{
    local host=$1
    ssh -o BatchMode=yes "$host" "set -e
        sudo apt-get purge -y -qq docker-ce docker-ce-cli containerd.io \
            docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras > /dev/null
        sudo apt-get autoremove -y -qq > /dev/null
        sudo rm -rf /var/lib/docker /var/lib/containerd /etc/docker
        sudo rm -f /etc/apt/sources.list.d/docker.list /etc/apt/keyrings/docker.asc
        echo \"$host: Docker Engine removed\""
}

echo "This removes the WizdomRun test harness from $SERVER and $LOAD,"
echo "including all database data and results stored there. Copy results off $LOAD first."
if (( UNINSTALL_DOCKER )); then
    echo "It also uninstalls Docker Engine from both machines."
fi
if (( ! ASSUME_YES )); then
    read -r -p "Type yes to continue: " answer
    if [ "$answer" != "yes" ]; then
        echo "cancelled"
        exit 1
    fi
fi

clean_load_machine
clean_server
if (( UNINSTALL_DOCKER )); then
    uninstall_docker "$LOAD"
    uninstall_docker "$SERVER"
fi
