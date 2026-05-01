#!/bin/bash
set -euo pipefail
/opt/coolercontrol-liqctld-venv/bin/python -m pip install \
    --only-binary=:all: \
    --no-binary=crcmod,docopt,smbus \
    'liquidctl==1.16.0' \
    'hidapi==0.15.0'
