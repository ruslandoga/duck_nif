defmodule DuckNIFTest do
  use ExUnit.Case
  use ExUnitProperties

  doctest DuckNIF
  doctest DuckNIF.Error

  describe "open/2" do
    test "fails on broken config" do
      assert_raise ArgumentError,
                   "Invalid Input Error: The following options were not recognized: sdf",
                   fn -> DuckNIF.open(":memory:", %{"sdf" => "asdf"}) end
    end

    test "fails on invalid path" do
      expanded_path = Path.expand("tmp/somewhere/test.db")

      assert_raise ArgumentError,
                   "IO Error: Cannot open file \"#{expanded_path}\": No such file or directory",
                   fn -> DuckNIF.open("tmp/somewhere/test.db", []) end
    end
  end

  describe "close/1" do
    setup do
      {:ok, db: DuckNIF.open()}
    end

    test "is no-op if already closed", %{db: db} do
      assert :ok == DuckNIF.close(db)
      assert :ok == DuckNIF.close(db)
    end

    test "fails future operations", %{db: db} do
      assert :ok == DuckNIF.close(db)
      assert_raise ArgumentError, fn -> DuckNIF.connect(db) end
    end
  end

  describe "disconnect/1" do
    setup do
      {:ok, conn: DuckNIF.connect(DuckNIF.open())}
    end

    test "is no-op if already disconnected", %{conn: conn} do
      assert :ok == DuckNIF.disconnect(conn)
      assert :ok == DuckNIF.disconnect(conn)
    end
  end

  test "a prepared statement keeps its connection alive across garbage collection" do
    stmt = DuckNIF.open() |> DuckNIF.connect() |> DuckNIF.prepare("SELECT ? AS answer")

    for value <- 1..20 do
      :erlang.garbage_collect()
      assert :ok = DuckNIF.bind_int64(stmt, 1, value)
      assert Help.fetch_chunks(DuckNIF.execute_prepared(stmt)) == [%{"answer" => [value]}]
    end

    assert :ok = DuckNIF.destroy_prepare(stmt)
    assert :ok = DuckNIF.destroy_prepare(stmt)
    assert_raise ArgumentError, fn -> DuckNIF.execute_prepared(stmt) end
  end

  test "an untyped NULL column returns one nil per row" do
    conn = DuckNIF.connect(DuckNIF.open())
    result = DuckNIF.query(conn, "SELECT NULL AS value FROM range(3)")
    assert Help.fetch_chunks(result) == [%{"value" => [nil, nil, nil]}]
  end

  test "the first index past the last configuration option raises an error" do
    index = DuckNIF.config_count()

    assert_raise ArgumentError, "argument error: #{index}", fn ->
      DuckNIF.get_config_flag(index)
    end
  end

  property "fetch_chunk preserves row order and NULLs across chunks" do
    conn = DuckNIF.connect(DuckNIF.open())

    # Exercise the edges of 64-bit validity masks and DuckDB's 2048-row vectors.
    boundaries = member_of([0, 1, 63, 64, 65, 2047, 2048, 2049, 4096, 4097])

    check all count <- one_of([boundaries, integer(0..5000)]),
              period <- integer(1..100),
              type <- member_of(~w(BIGINT HUGEINT UHUGEINT)) do
      result =
        DuckNIF.query(conn, """
        SELECT CASE WHEN i % #{period} <> 0 THEN i::#{type} END AS value
        FROM range(#{count}) t(i) ORDER BY i
        """)

      expected = for i <- 0..(count - 1)//1, do: if(rem(i, period) != 0, do: i)
      assert Enum.flat_map(Help.fetch_chunks(result), & &1["value"]) === expected
    end
  end

  test "reading string vector" do
    assert DuckNIF.open()
           |> DuckNIF.connect()
           |> DuckNIF.query(
             "SELECT CASE WHEN i%2=0 THEN CONCAT('short_', i) ELSE CONCAT('longstringprefix', i) END FROM range(10) t(i)"
           )
           |> DuckNIF.fetch_chunk()
           |> DuckNIF.data_chunk_get_vector(0) == [
             "short_0",
             "longstringprefix1",
             "short_2",
             "longstringprefix3",
             "short_4",
             "longstringprefix5",
             "short_6",
             "longstringprefix7",
             "short_8",
             "longstringprefix9"
           ]
  end

  describe "DUCKDB_TYPE" do
    setup do
      conn = DuckNIF.connect(DuckNIF.open())

      query = fn sql ->
        result = DuckNIF.query(conn, sql)

        assert [value] =
                 result
                 |> DuckNIF.fetch_chunk()
                 |> DuckNIF.data_chunk_get_vector(0)

        refute DuckNIF.fetch_chunk(result)

        value
      end

      {:ok, query: query}
    end

    test "DATE", %{query: query} do
      assert query.("select DATE '0000-01-01'") == ~D[0000-01-01]
      assert query.("select DATE '1970-01-01'") == ~D[1970-01-01]
      assert query.("select DATE '2024-01-01'") == ~D[2024-01-01]
    end

    property "DATE", %{query: query} do
      check all d <- Help.date() do
        assert query.("select DATE '#{d}'") == d
      end
    end

    test "TIME", %{query: query} do
      assert query.("select TIME '12:34:56'") == ~T[12:34:56.000000]
      assert query.("select TIME '12:34:56.123'") == ~T[12:34:56.123000]
      assert query.("select TIME '12:34:56.123456'") == ~T[12:34:56.123456]
    end

    property "TIME", %{query: query} do
      check all t <- Help.time() do
        assert query.("select TIME '#{t}'") == t
      end
    end

    test "TIMESTAMP", %{query: query} do
      assert query.("select TIMESTAMP '2024-01-01 12:00:00'") ==
               ~N[2024-01-01 12:00:00.000000]

      assert query.("select TIMESTAMP '2024-01-01 12:00:00.123'") ==
               ~N[2024-01-01 12:00:00.123000]

      assert query.("select TIMESTAMP '2024-01-01 12:00:00.123456'") ==
               ~N[2024-01-01 12:00:00.123456]

      assert query.("select TIMESTAMP '2024-01-01 12:00:00.123456789'") ==
               ~N[2024-01-01 12:00:00.123456]
    end

    property "TIMESTAMP", %{query: query} do
      check all t <- Help.naive_datetime() do
        assert query.("select TIMESTAMP '#{t}'") == t
      end
    end

    test "INTERVAL", %{query: query} do
      assert query.("select interval '1 day'") == Duration.new!(day: 1, microsecond: {0, 6})
      assert query.("select interval '2 months'") == Duration.new!(month: 2, microsecond: {0, 6})
      assert query.("select interval '1 year'") == Duration.new!(month: 12, microsecond: {0, 6})
      assert query.("select interval '3 weeks'") == Duration.new!(day: 21, microsecond: {0, 6})

      assert query.("select interval '1 hour'") ==
               Duration.new!(second: 3600, microsecond: {0, 6})

      assert query.("select interval '1 minute'") ==
               Duration.new!(second: 60, microsecond: {0, 6})

      assert query.("select interval '1 second'") == Duration.new!(second: 1, microsecond: {0, 6})
      assert query.("select interval '1 millisecond'") == Duration.new!(microsecond: {1000, 6})
      assert query.("select interval '123 microseconds'") == Duration.new!(microsecond: {123, 6})

      assert query.("select to_seconds(2000) ") ==
               Duration.new!(second: 2000, microsecond: {0, 6})

      assert query.(
               "select interval '1 year 2 months 3 days 4 hours 5 minutes 6 seconds 789 milliseconds'"
             ) ==
               Duration.new!(
                 month: 14,
                 day: 3,
                 second: 14706,
                 microsecond: {789_000, 6}
               )

      assert query.("select interval '-1 day -2 hours -3 minutes'") ==
               Duration.new!(day: -1, second: -7380, microsecond: {0, 6})

      assert query.("select interval '0' seconds") == Duration.new!(microsecond: {0, 6})
    end

    property "HUGEINT", %{query: query} do
      check all i <- integer() do
        assert query.("select HUGEINT '#{i}'") == i
      end

      check all i16 <- integer(-32768..32767) do
        assert query.("select HUGEINT '#{i16}'") == i16
      end

      check all i32 <- integer(-2_147_483_648..2_147_483_647) do
        assert query.("select HUGEINT '#{i32}'") == i32
      end

      check all i64 <- integer(-9_223_372_036_854_775_808..9_223_372_036_854_775_807) do
        assert query.("select HUGEINT '#{i64}'") == i64
      end

      check all i128 <-
                  integer(-0x80000000000000000000000000000000..0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) do
        assert query.("select HUGEINT '#{i128}'") == i128
      end

      check all upper <- integer(), lower <- integer() do
        i = Bitwise.bsl(upper, 64) + lower
        assert query.("select HUGEINT '#{i}'") == i
      end
    end
  end

  describe "bind and fetch" do
    setup do
      {:ok, conn: DuckNIF.connect(DuckNIF.open())}
    end

    test "a failed conversion leaves the statement ready for new bindings", %{conn: conn} do
      stmt = DuckNIF.prepare(conn, "SELECT CAST(? AS INTEGER) AS answer")
      DuckNIF.bind_varchar(stmt, 1, "invalid")
      error = assert_raise DuckNIF.Error, fn -> DuckNIF.execute_prepared(stmt) end
      assert error.message =~ "invalid"

      DuckNIF.bind_int64(stmt, 1, 42)
      assert Help.fetch_chunks(DuckNIF.execute_prepared(stmt)) == [%{"answer" => [42]}]
    end

    property "repeated parameter names share one binding", %{conn: conn} do
      check all names <- list_of(member_of(~w(a b c)), min_length: 1, max_length: 16) do
        stmt = DuckNIF.prepare(conn, "SELECT " <> Enum.map_join(names, ", ", &("$" <> &1)))
        parameters = Enum.uniq(names)
        assert DuckNIF.nparams(stmt) == length(parameters)

        for {name, index} <- Enum.with_index(parameters, 1) do
          assert DuckNIF.bind_parameter_index(stmt, name) == index
          assert DuckNIF.parameter_name(stmt, index) == name
          assert :ok = DuckNIF.bind_varchar(stmt, index, name)
        end

        chunk = DuckNIF.fetch_chunk(DuckNIF.execute_prepared(stmt))

        for {name, column} <- Enum.with_index(names) do
          assert DuckNIF.data_chunk_get_vector(chunk, column) == [name]
        end
      end
    end

    property "all supported data types", %{conn: conn} do
      stmt =
        DuckNIF.prepare(
          conn,
          """
          select
            $date as date,
            $time as time,
            $timestamp as timestamp,
            $bool as bool,
            $text as text,
            $blob as blob,
            typeof($text) as text_type,
            typeof($blob) as blob_type,
            $i64 as i64,
            $i128 as i128,
            $u128 as u128,
            $u64 as u64,
            $f64 as f64,
            $null as null
          ;
          """
        )

      check all bool <- boolean(),
                text <- string(:printable),
                blob <- binary(),
                i64 <- integer(-0x8000000000000000..0x7FFFFFFFFFFFFFFF),
                u64 <- integer(0..0xFFFFFFFFFFFFFFFF),
                f64 <- float(),
                date <- Help.date(),
                time <- Help.time(),
                timestamp <- Help.naive_datetime(),
                hugeint <-
                  integer(-0x80000000000000000000000000000000..0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF),
                uhugeint <- integer(0..0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF) do
        DuckNIF.bind_boolean(stmt, DuckNIF.bind_parameter_index(stmt, "bool"), bool)
        DuckNIF.bind_varchar(stmt, DuckNIF.bind_parameter_index(stmt, "text"), text)
        DuckNIF.bind_blob(stmt, DuckNIF.bind_parameter_index(stmt, "blob"), blob)
        DuckNIF.bind_int64(stmt, DuckNIF.bind_parameter_index(stmt, "i64"), i64)
        DuckNIF.bind_hugeint(stmt, DuckNIF.bind_parameter_index(stmt, "i128"), hugeint)
        DuckNIF.bind_uint64(stmt, DuckNIF.bind_parameter_index(stmt, "u64"), u64)
        DuckNIF.bind_uhugeint(stmt, DuckNIF.bind_parameter_index(stmt, "u128"), uhugeint)
        DuckNIF.bind_double(stmt, DuckNIF.bind_parameter_index(stmt, "f64"), f64)
        DuckNIF.bind_date(stmt, DuckNIF.bind_parameter_index(stmt, "date"), date)
        DuckNIF.bind_time(stmt, DuckNIF.bind_parameter_index(stmt, "time"), time)
        DuckNIF.bind_timestamp(stmt, DuckNIF.bind_parameter_index(stmt, "timestamp"), timestamp)

        null_index = DuckNIF.bind_parameter_index(stmt, "null")
        assert :ok = DuckNIF.bind_int64(stmt, null_index, i64)
        assert :ok = DuckNIF.bind_null(stmt, null_index)

        assert Help.fetch_chunks(DuckNIF.execute_prepared(stmt)) === [
                 %{
                   "blob" => [blob],
                   "blob_type" => ["BLOB"],
                   "bool" => [bool],
                   "f64" => [f64],
                   "i64" => [i64],
                   "null" => [nil],
                   "text" => [text],
                   "text_type" => ["VARCHAR"],
                   "u64" => [u64],
                   "date" => [date],
                   "time" => [time],
                   "timestamp" => [timestamp],
                   "i128" => [hugeint],
                   "u128" => [uhugeint]
                 }
               ]
      end
    end
  end
end
