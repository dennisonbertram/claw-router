#!/bin/bash
# cap.sh <out> <SHOW> <left> <main1> <main2>
F="$(cd "$(dirname "$0")" && pwd)"; A="/Applications/Claw Router.app"; st=$F/cache/state-$1; mkdir -p $st; cp -R $F/../menubar $F/home/
for x in claude claude2 codex devin; do [ -n "$NEW" ] || touch $st/$x; done; echo $3 > $st/left; echo $4 > $st/main1; echo $5 > $st/main2
before=$(pgrep -f "$A/Contents/MacOS/ClawRouter" | sort)
open -n -a "$A" --env CLAWROUTER_SHOW=$2 --env CLAWROUTER_LOOK=dark --env CLAWROUTER_HOME=$F/home --env CLAWROUTER_DEMO_STATE=$st
perl -e 'select undef,undef,undef,4.5'; p=$(comm -13 <(echo "$before") <(pgrep -f "$A/Contents/MacOS/ClawRouter" | sort) | head -1)
i=$(swift $F/window.swift $p); [ -n "$i" ] && screencapture -x -o -l$i $F/ui/$1.png && echo "$1 $(sips -g pixelWidth -g pixelHeight $F/ui/$1.png | grep -o '[0-9]*$' | tr '\n' ' ')"; [ -n "$p" ] && kill $p
