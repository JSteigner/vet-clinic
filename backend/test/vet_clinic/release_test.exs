defmodule VetClinic.ReleaseTest do
  use VetClinic.DataCase, async: true

  import ExUnit.CaptureLog

  alias DBConnection.ConnectionError

  alias VetClinic.Owners.Owner
  alias VetClinic.Release

  describe "with_db_retries/2" do
    test "retries a connection error until the call succeeds" do
      calls = :counters.new(1, [])
      fun = failing(calls, 2)

      log =
        capture_log(fn ->
          assert Release.with_db_retries(fun, delay_ms: 0) == :ok
        end)

      assert :counters.get(calls, 1) == 3
      assert log =~ "Database not reachable (down), retrying in 0 ms (9 attempt(s) left)"
    end

    test "raises any other error at once" do
      calls = :counters.new(1, [])

      fun = fn ->
        :counters.add(calls, 1, 1)
        raise ArgumentError, "bad query"
      end

      assert_raise ArgumentError, fn -> Release.with_db_retries(fun, delay_ms: 0) end
      assert :counters.get(calls, 1) == 1
    end

    test "gives up after the attempts run out, raising the last connection error" do
      calls = :counters.new(1, [])
      fun = failing(calls, 5)

      capture_log(fn ->
        assert_raise ConnectionError, "down", fn ->
          Release.with_db_retries(fun, attempts: 3, delay_ms: 0)
        end
      end)

      assert :counters.get(calls, 1) == 3
    end
  end

  describe "migrate/0" do
    test "runs the pending migrations, of which the test database has none" do
      assert Release.migrate() == :ok
    end
  end

  describe "seed_demo/0" do
    test "loads the demo data into an empty database" do
      assert {:ok, %{vets: 3, owners: 4, pets: 8}} = Release.seed_demo()
      assert Repo.aggregate(Owner, :count) == 4
    end

    test "leaves a database with data alone" do
      vet_fixture()

      assert Release.seed_demo() == {:error, :not_empty}
      assert Repo.aggregate(Owner, :count) == 0
    end
  end

  # A function that raises a connection error on its first `failures` calls,
  # then returns :ok, counting its calls in `calls`.
  defp failing(calls, failures) do
    fn ->
      :counters.add(calls, 1, 1)

      if :counters.get(calls, 1) <= failures,
        do: raise(ConnectionError, "down"),
        else: :ok
    end
  end
end
