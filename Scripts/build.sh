#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
arch=$(uname -m)
output="dist/Reframe-macOS-$arch.zip"
if [[ -L .build || -L dist || -L "$output" || ( -e "$output" && ! -f "$output" ) ]]; then
    echo "Unsafe build or output path" >&2
    exit 1
fi
mkdir -p .build dist
stage=$(mktemp -d .build/bundle.XXXXXX)
app="$stage/Reframe Preview.app"
# Keep failed builds for inspection without leaving a discoverable app.
retire_stage() {
    if [[ -d "$app" ]]; then
        mv "$app" "$stage/Reframe.previous"
    fi
}
trap retire_stage EXIT
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" .build/Reframe.iconset
cp Resources/Info.plist "$contents/"
cp LICENSE "$contents/Resources/"
docs="$(rustc --print sysroot)/share/doc/rust"
if [[ -f "$docs/COPYRIGHT-library.html" && -d "$docs/licenses" ]]; then
    mkdir -p "$contents/Resources/rust/licenses"
    cp "$docs/COPYRIGHT-library.html" "$contents/Resources/rust/"
    cp "$docs"/licenses/*.txt "$contents/Resources/rust/licenses/"
else
    echo "Warning: Rust standard library notices unavailable in the toolchain" >&2
fi
cargo build --manifest-path engine/Cargo.toml --release --locked --target-dir engine/target
swiftc -swift-version 5 -parse-as-library -target "$arch-apple-macosx14.0" -O -Xlinker -S -Xlinker -dead_strip \
    -strict-concurrency=complete -warnings-as-errors -import-objc-header engine/include/ReframeCore.h \
    Sources/{Core,Mac,App}/*.swift engine/target/release/libreframe_core.a -o "$contents/MacOS/Reframe"
swift Scripts/Icon.swift
iconutil -c icns .build/Reframe.iconset -o "$contents/Resources/Reframe.icns"
# Reject local build paths. A read error must also prevent distribution.
: "${HOME:?Cannot verify build paths without HOME}"
if LC_ALL=C grep -raFq -e "${HOME%/}/" -e '/Users/' "$contents" 2>/dev/null; then
    echo "Refusing to package a local user path" >&2
    exit 1
elif [[ $? -ne 1 ]]; then
    echo "Could not verify bundle paths" >&2
    exit 1
fi
codesign --sign - "$app"
codesign --verify --strict "$app"
# Preserve executable mode without AppleDouble files or extended attributes.
(cd "$stage" && /usr/bin/zip -q -X -r Reframe.zip "Reframe Preview.app")
retire_stage
if [[ -f "$output" ]]; then
    mv "$output" "$stage/Reframe.zip.previous"
fi
mv "$stage/Reframe.zip" "$output"
echo "$output"
