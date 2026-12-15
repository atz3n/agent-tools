#!/bin/bash


###################################################################################################
# CONFIGURATION
###################################################################################################

SCRIPTS=("pia")


###################################################################################################
# DEFINES
###################################################################################################

HERE="$(pwd)/$(dirname $0)"
TARGET_DIR="$HOME/.local/bin"


###################################################################################################
# MAIN
###################################################################################################

mkdir -p "${TARGET_DIR}"

for script in "${SCRIPTS[@]}"; do
    SRC="${HERE}/${script}.sh"
    DST="${TARGET_DIR}/${script}"

    if [ -f "${SRC}" ]; then
        rm -f "${DST}"
        cp "${SRC}" "${DST}"
        chmod +x "${DST}"
        echo "[INFO] Installed: ${DST}"
    else
        echo "[WARN] Source not found: ${SRC} — skipping."
    fi
done

case ":${PATH}:" in
    *":${TARGET_DIR}:"*) ;;
    *) echo "[WARN] ${TARGET_DIR} is not in your PATH — add it to call 'pia' directly." ;;
esac

LIB_DIR="${HOME}/.pia/lib/pia-dind"
mkdir -p "${LIB_DIR}"
GUARD="${HERE}/../docker/pia-dind/guard.sh"
if [ -f "${GUARD}" ]; then
    cp "${GUARD}" "${LIB_DIR}/guard.sh"
    chmod +x "${LIB_DIR}/guard.sh"
    echo "[INFO] Installed: ${LIB_DIR}/guard.sh"
else
    echo "[WARN] guard.sh not found — 'pia --docker' will refuse to start daemons."
fi
