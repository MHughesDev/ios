#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ ! -f mac/orbit/host.py ]; then
    echo "Missing Mac dependency. Run git submodule update --init from the checkout."
    exit 1
fi
exec python3 simulator.py open
