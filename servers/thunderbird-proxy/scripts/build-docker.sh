#!/bin/bash


###################################################################################################
# CONFIGURATION
###################################################################################################

IMAGE_NAME="thunderbird-proxy"
FORCE_AMD64=false


###################################################################################################
# PARAMETER PARSING
###################################################################################################

while getopts "h?f?" opt; do
    case "$opt" in
    h)
        echo "Parameter: [<value> / (flag)]"
        echo "-f  (force amd64 architecture image)"
        exit 0
        ;;
    f)
        FORCE_AMD64=true
        ;;
    esac
done


###################################################################################################
# DEFINES
###################################################################################################

HERE="$(cd "$(dirname "$0")" && pwd)"
DOCKER_FILE="${HERE}/../docker/Dockerfile"
CONTEXT_PATH="${HERE}/.."


###################################################################################################
# MAIN
###################################################################################################

# multi-arch build -> https://blog.jaimyn.dev/how-to-build-multi-architecture-docker-images-on-an-m1-mac/
BUILD_CMD="build"
if [ ${FORCE_AMD64} == true ]; then
    BUILD_CMD="buildx build --platform linux/amd64 --load"
fi

echo "[INFO] Building image ${IMAGE_NAME}..."
docker ${BUILD_CMD} -f ${DOCKER_FILE} ${CONTEXT_PATH} -t ${IMAGE_NAME}
echo "[INFO] Done."
