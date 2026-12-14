#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build
set -- Tests/main.swift
for x in Sources/*.swift; do
  if [ -f "$x" ] && [ "$x" != 'Sources/main.swift' ]; then set -- "$@" "$x"; fi
done
xcrun swiftc -whole-module-optimization -swift-version 5 -target "$(uname -m)-apple-macos13.0" "$@" -o build/Tests
./build/Tests
