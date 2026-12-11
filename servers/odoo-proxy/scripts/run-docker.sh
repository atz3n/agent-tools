#!/bin/bash

# Runs the odoo-proxy Docker container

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

# Read credentials from secret files and export as environment variables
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

# The network agent containers share with this service. The compose file declares it
# external, so it must exist before compose starts; already existing is success, and
# the engine's own words are the only useful thing to print when it is not.
pia_network_out="$(docker network create --subnet "${PIA_NETWORK_SUBNET:-10.197.0.0/16}" pia-network 2>&1)" ||
    { docker network inspect pia-network >/dev/null 2>&1 ||
      { echo "[Error] Network 'pia-network' can be neither created nor inspected: ${pia_network_out}"; exit 1; }; }

cd ../docker
docker compose -p ${PROJECT_NAME} up -d
