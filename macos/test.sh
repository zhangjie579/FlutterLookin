#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/mac
swiftc -target "$(uname -m)-apple-macosx13.0" -swift-version 5 -module-cache-path "$PWD/build/mac/modules" macos/tests/main.swift macos/{Connection,Model,Stage,Inspector,Measurement,Preferences}.swift -o build/mac/layout-tests
build/mac/layout-tests "${1:?Supply a saved snapshot of example/lib/layers.dart}" "${@:2}"
