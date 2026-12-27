# DuckNIF

DuckNIF gives Elixir programs low-level access to the DuckDB C API.
For a higher-level library, see [Ectuck](https://github.com/ruslandoga/ectuck).

## Requirements

Use Elixir 1.20 or later with Erlang/OTP 27 or later. CI tests DuckDB 2.0.1
on OTP 27, OTP 28, and the latest OTP release.

Release builds target NIF API 2.18 on Apple Silicon and on 64-bit Linux
(x86 or ARM, glibc or musl). Each archive includes DuckDB. If no matching
archive is available, Mix builds from source.

## Example

```elixir
Mix.install([{:duck_nif, github: "ruslandoga/duck_nif"}])

db = DuckNIF.open(":memory:", %{"max_memory" => "1GB"})
conn = DuckNIF.connect(db)

stmt =
  DuckNIF.prepare(conn, """
  SELECT * FROM (VALUES
    (112, 'Hello, ' || $database || '!', today(), -1.0),
    (105, 'Insert a lot of rows per batch', today() - 1, 1.41421),
    (101, 'Sort your data based on your commonly-used queries', today() + 1, 2.718),
    (115, 'Granules are the smallest chunks of data read', $day, $pi)
  ) AS my_first_table(user_id, message, timestamp, metric)
  """)

DuckNIF.bind_varchar(stmt, DuckNIF.bind_parameter_index(stmt, "database"), "ClickHouse")
DuckNIF.bind_double(stmt, DuckNIF.bind_parameter_index(stmt, "pi"), 3.14159)
DuckNIF.bind_date(stmt, DuckNIF.bind_parameter_index(stmt, "day"), ~D[2025-03-14])

result = DuckNIF.execute_prepared(stmt)

read_chunks =
  fn result ->
    Stream.repeatedly(fn -> DuckNIF.fetch_chunk(result) end)
    |> Stream.take_while(&is_reference/1)
    |> Enum.map(fn chunk ->
      Map.new(0..(DuckNIF.column_count(result) - 1), fn i ->
        {DuckNIF.column_name(result, i), DuckNIF.data_chunk_get_vector(chunk, i)}
      end)
    end)
  end

read_chunks.(result)
# [
#   %{
#     "message" => ["Hello, ClickHouse!", "Insert a lot of rows per batch",
#      "Sort your data based on your commonly-used queries",
#      "Granules are the smallest chunks of data read"],
#     "metric" => [-1.0, 1.41421, 2.718, 3.14159],
#     "timestamp" => [~D[2026-07-15], ~D[2026-07-14], ~D[2026-07-16],
#      ~D[2025-03-14]],
#     "user_id" => ~c"pies"
#   }
# ]
```

See the [doctests](lib/duck_nif.ex) and [tests](test) for more examples.

## Build and test from source

Development and test builds use the C code in this checkout. Install a C
compiler, Make, and the DuckDB headers and shared library. On macOS, the
Makefile finds DuckDB installed with `brew install duckdb`.

To use the same DuckDB build as CI, download the archive for your
[target](.github/download-duckdb.sh). This example uses x86-64 Linux with glibc.

```sh
export DUCK_NIF_LIB_DIR="$PWD/tmp/libduckdb"
sh .github/download-duckdb.sh x86_64-linux-gnu
```

Run `mix deps.get` and `mix test`. If you switch DuckDB installations,
run `MIX_ENV=test mix clean` before testing again.

To include the S3 tests, run `docker compose up --wait minio` before
`mix test --include minio`. Run `docker compose down` when you finish.
