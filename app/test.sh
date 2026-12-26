#!/bin/bash
# The app's tests, with made-up accounts (demo/cr) in place of the real ones.
set -euo pipefail
cd "$(dirname "$0")"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/home"; cp -R ../menubar demo/cr "$T/home/"
CLAWROUTER_HOME="$T/home" CLAWROUTER_DEMO_STATE="$T/state" CLAWROUTER_DEMO_WAIT=0 swift test
