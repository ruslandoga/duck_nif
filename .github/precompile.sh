#!/bin/sh
set -eu

export MIX_ENV=prod
export CC_PRECOMPILER_PRECOMPILE_ONLY_LOCAL=true
export ELIXIR_MAKE_CACHE_DIR="$PWD/cache"
export DUCK_NIF_LIB_DIR="$PWD/libduckdb"

mkdir -p "$ELIXIR_MAKE_CACHE_DIR"
mix deps.get --only prod --check-locked
mix elixir_make.precompile

# Load the archive from the local cache. Fail if Mix tries to build from source.
MAKE=false mix run -e '
  IO.puts(DuckNIF.library_version())
  conn = DuckNIF.connect(DuckNIF.open())
  result = DuckNIF.query(conn, "SELECT 42")
  [42] = DuckNIF.data_chunk_get_vector(DuckNIF.fetch_chunk(result), 0)
'
