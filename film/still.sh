#!/bin/bash
# still.sh SHOT FRAMES [W H SPP]   quick look: renders frames, then grades them into look/
cd "$(dirname "$0")"; rm -rf cache/look-$1; blender -b --factory-startup -P film.py -- $1 cache/look-$1 ${3:-960} ${4:-540} ${5:-32} $2 2>&1 | grep -E 'FRAME|Error|error|line [0-9]|File' | head -30
