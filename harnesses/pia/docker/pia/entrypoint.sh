#!/bin/sh

if [ "$#" -gt 0 ]; then
    exec "$@"
fi

if command -v pia-monitor > /dev/null 2>&1; then
    pia-monitor log > /dev/null 2>&1 &
fi

exec sleep infinity
