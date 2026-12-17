#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
name=${1:?pass Live, Render, Example, Integration, Interactive, Menu, Server, or Command}; shift
case "$name" in Live|Render|Example|Integration|Interactive|Menu|Server|Command) ;; *) exit 2;; esac
build_test() {
    set -- "Tests/$name.swift"
    for f in Sources/*.swift; do
        if [ "$f" != Sources/main.swift ]; then set -- "$@" "$f"; fi
    done
    mkdir -p build
    xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos13.0" -O -whole-module-optimization "$@" -o "build/$name"
}
build_test
if [ "${1:-}" = "--build-only" ]; then exit 0; fi
"build/$name" "$@"
