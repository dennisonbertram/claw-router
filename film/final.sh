#!/bin/bash
# final.sh CODEDIR FRAMESDIR W H SPP   every shot at full quality, two at a time. Finished frames are kept, so it can be started again.
cd "$(dirname "$0")"; mkdir -p log; C=$1; O=$2; W=$3; H=$4; S=$5
one(){ blender -b --factory-startup -P $C/film.py -- $1 $O $W $H $S >log/$(basename $O)-$1.txt 2>&1; echo "$1 done $(ls $O | wc -l)"; }
( for s in run menu sign; do one $s; done ) & ( for s in weave tools setup; do one $s; done ) & wait
