#!/usr/bin/env bash
set -euo pipefail

# Build-time dependency only. The WoW addon has no native library dependency.
revision=9e1f07b159d3cb777f1c67ed31fc11fd117986f4
archive_sha256=e753b45fbc410031bd69cb278180ae31fa0d5430d0c3e662e3a3b100467ce0b3
destination="${1:-/tmp/forever-map-build/meshopt}"
mkdir -p -- "$destination"
stage="$(mktemp -d "$destination/.compile.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT

curl --fail --location --silent --show-error --max-time 120 \
    "https://codeload.github.com/zeux/meshoptimizer/tar.gz/$revision" \
    --output "$stage/source.tar.gz"
printf '%s  %s\n' "$archive_sha256" "$stage/source.tar.gz" | sha256sum --check -
tar -xzf "$stage/source.tar.gz" -C "$stage"
source_dir="$stage/meshoptimizer-$revision"
"${CXX:-c++}" -std=c++11 -O3 -fPIC -shared -Wl,--no-undefined \
    "$source_dir/src/simplifier.cpp" "$source_dir/src/allocator.cpp" \
    -o "$stage/libmeshopt.so"
mv -- "$stage/libmeshopt.so" "$destination/libmeshopt.so"
