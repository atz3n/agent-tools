#!/bin/bash


###################################################################################################
# CONFIGURATION
###################################################################################################

PROJECT_NAME="tasks-server"


###################################################################################################
# PARAMETER PARSING
###################################################################################################

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help)
      echo "Usage: $0 [OPTIONS]"
      echo ""
      echo "Options:"
      echo "  --help  Display this help message"
      exit 0
      ;;
    *)
      echo "[ERROR] Unknown option: $1"
      echo "Run '$0 --help' for usage."
      exit 1
      ;;
  esac
done


###################################################################################################
# DEFINES
###################################################################################################

HERE="$(cd "$(dirname "$0")" && pwd)"


###################################################################################################
# MAIN
###################################################################################################

cd "${HERE}/.."

FAILED=false

echo "[INFO] Testing ${PROJECT_NAME}..."

if ! python3 -c "import cryptography" 2>/dev/null; then
  echo "[ERROR] Missing dependency 'cryptography'. Install pyproject.toml dependencies: pip install cryptography==51.0.1"
  exit 1
fi

echo "[INFO] Running unittest..."
if ! python3 -m unittest discover -s tests -v ; then
  FAILED=true
fi

if command -v node > /dev/null 2>&1; then
  echo "[INFO] Running UI node tests..."
  if ! node --test ui/__test__/*.test.mjs ; then
    FAILED=true
  fi
else
  echo "[WARN] node not found — UI node tests skipped."
fi

if $FAILED; then
  echo "[ERROR] Tests failed."
  exit 1
fi

echo "[INFO] All tests passed."
