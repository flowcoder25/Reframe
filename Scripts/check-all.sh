#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
if [[ "${1:-}" == "--ui-only" ]]; then
    checks=(Tests/UIChecks.swift)
elif [[ $# -eq 0 ]]; then
    cargo test --manifest-path engine/Cargo.toml --locked --target-dir engine/target
    checks=(Tests/*Checks.swift)
else
    echo "Usage: $0 [--ui-only]" >&2
    exit 2
fi
cargo build --manifest-path engine/Cargo.toml --release --locked --target-dir engine/target
for test in "${checks[@]}"; do
    name=$(basename "$test" .swift)
    echo "Checking $name"
    swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
        -strict-concurrency=complete -warnings-as-errors -D UI_CHECK \
        -import-objc-header engine/include/ReframeCore.h Sources/{Core,Mac,App}/*.swift \
        "$test" engine/target/release/libreframe_core.a -o ".build/$name"
    case "$name" in
        UIChecks|MacChecks)
            if [[ "${REFRAME_HEADLESS:-0}" == 1 ]]; then
                echo "SKIP: $name runtime (REFRAME_HEADLESS=1)"
                continue
            fi
            ;;
    esac
    ".build/$name"
done
