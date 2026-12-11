#!/bin/bash

# Runs the docker-compose project

###################################################################################################
# CONFIGURATION
###################################################################################################

PROJECT_NAME="llm-proxy"


###################################################################################################
# DEFINES
###################################################################################################

HERE="$(cd "$(dirname "$0")" && pwd)"


###################################################################################################
# MAIN
###################################################################################################

cd ${HERE}

if [ -f "../secrets/openrouter-api-key.txt" ]; then
    export OPENROUTER_API_KEY=$(cat ../secrets/openrouter-api-key.txt)
else
    echo "[Warning] openrouter-api-key.txt missing — the /openrouter route will be disabled."
fi

if [ -f "../secrets/llm-proxy-token.txt" ]; then
    export LLM_PROXY_TOKEN=$(cat ../secrets/llm-proxy-token.txt)
fi

# The network agent containers share with this service. The compose file declares it
# external, so it must exist before compose starts; already existing is success.
docker network create --subnet "${PIA_NETWORK_SUBNET:-10.197.0.0/16}" pia-network >/dev/null 2>&1 ||
    docker network inspect pia-network >/dev/null 2>&1 || { echo "[Error] Network 'pia-network' can be neither created nor inspected."; exit 1; }

cd ../docker
docker compose -p ${PROJECT_NAME} up -d
