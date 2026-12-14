#!/bin/sh
# The default suite uses synthetic quota cards, an ephemeral loopback server,
# and one temporary Keychain item. Do not run Live or Render in CI.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
XDG_CONFIG_HOME=$(mktemp -d "${TMPDIR:-$PWD/build}/magpie-test.XXXXXX")
export XDG_CONFIG_HOME
trap 'rmdir "$XDG_CONFIG_HOME"' EXIT
/usr/bin/python3 -B Tests/test_metadata.py
sh test.sh
/usr/bin/python3 -B Tests/fixture.py
sh build.sh
codesign --verify --strict --verbose=2 build/MagpieQuota.app
