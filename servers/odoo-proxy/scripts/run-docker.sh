#!/bin/bash


###################################################################################################
# CONFIGURATION
###################################################################################################

PROJECT_NAME="odoo-proxy"


###################################################################################################
# DEFINES
###################################################################################################

HERE="$(cd "$(dirname "$0")" && pwd)"


###################################################################################################
# MAIN
###################################################################################################

cd ${HERE}

for secret in db url user password; do
    if [ ! -f "../secrets/odoo-${secret}.txt" ]; then
        echo "[Error] secrets/odoo-${secret}.txt missing"
        exit 1
    fi
done

export ODOO_DB="$(cat ../secrets/odoo-db.txt)"
export ODOO_URL="$(cat ../secrets/odoo-url.txt)"
export ODOO_USER="$(cat ../secrets/odoo-user.txt)"
export ODOO_PASSWORD="$(cat ../secrets/odoo-password.txt)"

pia_network_out="$(docker network create --subnet "${PIA_NETWORK_SUBNET:-10.197.0.0/16}" pia-network 2>&1)" ||
    { docker network inspect pia-network >/dev/null 2>&1 ||
      { echo "[Error] Network 'pia-network' can be neither created nor inspected: ${pia_network_out}"; exit 1; }; }

cd ../docker
docker compose -p ${PROJECT_NAME} up -d
