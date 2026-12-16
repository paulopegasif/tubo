#!/bin/bash
# Compiles everything except the app's entry point together with Tests/main.swift and runs it.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -target "$(uname -m)-apple-macosx14.0" \
    Sources/{BrowserDetector,Components,DownloaderService,Failure,Models,ProcessRunner,ProjectLinks,UpdateChecker}.swift \
    Tests/main.swift -o build/tests
build/tests
