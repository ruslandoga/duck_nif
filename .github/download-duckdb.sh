#!/bin/sh
set -eu

version=2.0.1
case "$1" in
  aarch64-apple-darwin)
    platform=osx-arm64
    sha256=d71e4800350f1135bc3f80a2e5cbcc01e199ca03759edf5a376db308b514b341 ;;
  aarch64-linux-gnu)
    platform=linux-arm64
    sha256=811e8b4d0226f5e531f583aadc798070ffb33b350e3823be563a2ebeb2c68593 ;;
  x86_64-linux-gnu)
    platform=linux-amd64
    sha256=e25502612fed533a243b61f23a2a574daad030e7e88906222a5f0ab30d06769e ;;
  aarch64-linux-musl)
    platform=linux-arm64-musl
    sha256=229e78f13ba9ca71c75a537dc950b5908b492b18d0fdc1b894d308b28ea3cc75 ;;
  x86_64-linux-musl)
    platform=linux-amd64-musl
    sha256=8c6309a332e9839e00eb766ea90e671b1e46b186a94f4aae69d3593ea16709a6 ;;
  *)
    echo "Unsupported DuckDB target $1" >&2
    exit 1 ;;
esac

archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
curl -fsSL --retry 3 \
  "https://github.com/duckdb/duckdb/releases/download/v$version/duckdb-shared-libs-$platform.tar.gz" \
  -o "$archive"
echo "$sha256  $archive" | shasum -a 256 -c -
mkdir -p "$DUCK_NIF_LIB_DIR"
tar -xzf "$archive" -C "$DUCK_NIF_LIB_DIR"
