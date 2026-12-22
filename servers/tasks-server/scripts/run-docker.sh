#!/bin/bash


###################################################################################################
# CONFIGURATION
###################################################################################################

PROJECT_NAME="tasks-server"


###################################################################################################
# DEFINES
###################################################################################################

HERE="$(cd "$(dirname "$0")" && pwd)"


###################################################################################################
# MAIN
###################################################################################################

cd ${HERE}

if [ -f "../secrets/admin-token.txt" ]; then
    export ADMIN_TOKEN=$(cat ../secrets/admin-token.txt)
fi

if [ -f "../secrets/token-enc-key.txt" ]; then
    export TOKEN_ENC_KEY=$(cat ../secrets/token-enc-key.txt)
fi

mkdir -p ../data-auth

pia_network_out="$(docker network create --subnet "${PIA_NETWORK_SUBNET:-10.197.0.0/16}" pia-network 2>&1)" ||
    { docker network inspect pia-network >/dev/null 2>&1 ||
      { echo "[Error] Network 'pia-network' can be neither created nor inspected: ${pia_network_out}"; exit 1; }; }

cd ../docker
docker compose -p ${PROJECT_NAME} up -d
