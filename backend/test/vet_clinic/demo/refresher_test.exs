defmodule VetClinic.Demo.RefresherTest do
  # Not async: the refresh truncates tables, which waits for every other open
  # transaction on them. That also lets the process under test share this
  # test's database connection.
  use VetClinic.DataCase, async: false

  import ExUnit.CaptureLog

  alias VetClinic.Clinic
  alias VetClinic.Demo.Refresher

  test "loads the demo data when it starts" do
    start_refresher()

    assert length(Clinic.list_owners()) == 4
  end

  test "checks once a day" do
    pid = start_refresher(refresh: reporting_refresh())
    assert_received :refresh_called

    check_now(pid)
    refute_received :refresh_called
  end

  test "checks again once the clinic's day has changed" do
    pid = start_refresher(refresh: reporting_refresh())
    assert_received :refresh_called

    yesterday = Date.add(Clinic.today(), -1)
    :sys.replace_state(pid, &%{&1 | checked_on: yesterday})

    check_now(pid)
    assert_received :refresh_called
  end

  test "survives a database error and tries again" do
    test_pid = self()
    calls = :counters.new(1, [])

    refresh = fn ->
      :counters.add(calls, 1, 1)
      if :counters.get(calls, 1) == 1, do: raise(DBConnection.ConnectionError, "down")
      send(test_pid, :refresh_succeeded)
      {:ok, :current}
    end

    log =
      capture_log(fn ->
        start_refresher(refresh: refresh, retry_ms: 0)
        assert_receive :refresh_succeeded
      end)

    assert log =~ "Demo refresh failed (down), retrying in 0 ms"
  end

  describe "await_first_check/1" do
    test "returns once the refresh has finished" do
      test_pid = self()

      refresh = fn ->
        Process.sleep(50)
        send(test_pid, :refresh_finished)
        {:ok, :refreshed}
      end

      start_supervised!({Refresher, refresh: refresh})

      assert Refresher.await_first_check() == :ok
      assert_received :refresh_finished
    end

    test "gives up when the refresh takes too long" do
      start_supervised!({Refresher, refresh: fn -> Process.sleep(:infinity) end})

      log = capture_log(fn -> assert Refresher.await_first_check(10) == :ok end)

      assert log =~ "Not waiting any longer for the demo data"
    end

    test "returns at once when demo mode is off" do
      assert Refresher.await_first_check() == :ok
    end
  end

  # Returns once the first check has finished: the process answers only
  # after its handle_continue.
  defp start_refresher(opts \\ []) do
    pid = start_supervised!({Refresher, opts})
    :sys.get_state(pid)
    pid
  end

  defp check_now(pid) do
    send(pid, :check)
    :sys.get_state(pid)
  end

  defp reporting_refresh do
    test_pid = self()

    fn ->
      send(test_pid, :refresh_called)
      {:ok, :current}
    end
  end
end
