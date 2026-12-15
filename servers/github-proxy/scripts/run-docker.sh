#!/bin/bash


###################################################################################################
# CONFIGURATION
###################################################################################################

PROJECT_NAME="gh-proxy"


###################################################################################################
# DEFINES
###################################################################################################

HERE="$(cd "$(dirname "$0")" && pwd)"


###################################################################################################
# MAIN
###################################################################################################

cd ${HERE}

if [ ! -f "../secrets/github-personal-access-token.txt" ]; then
    echo "[Error] github-personal-access-token.txt missing"
    exit 1
fi

export GITHUB_PERSONAL_ACCESS_TOKEN=$(cat ../secrets/github-personal-access-token.txt)

pia_network_out="$(docker network create --subnet "${PIA_NETWORK_SUBNET:-10.197.0.0/16}" pia-network 2>&1)" ||
    { docker network inspect pia-network >/dev/null 2>&1 ||
      { echo "[Error] Network 'pia-network' can be neither created nor inspected: ${pia_network_out}"; exit 1; }; }

cd ../docker
docker compose -p ${PROJECT_NAME} up -d
