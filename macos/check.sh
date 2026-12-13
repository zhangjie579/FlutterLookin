#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swiftc -swift-version 5 -target arm64-apple-macosx13.0 -module-cache-path "$PWD/build/mac/modules" -typecheck macos/main.swift macos/Connection.swift macos/Stage.swift macos/Model.swift macos/Inspector.swift macos/Measurement.swift macos/Preferences.swift
