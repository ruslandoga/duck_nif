## Documentation

Explain changes in the PR description. Add documentation to source files only when the user asks for it.

## Architecture

Before changing existing behavior, check for relevant decisions in `docs/adr/`.

## Issues

Use GitHub Issues for specs and tickets.

## Object storage tests

`test/test_helper.exs` excludes `:minio` tests when MinIO is unavailable. For object storage changes, start it with `docker compose up -d minio` and confirm the tagged tests in `test/minio_test.exs` and `test/parquet_test.exs` ran.
