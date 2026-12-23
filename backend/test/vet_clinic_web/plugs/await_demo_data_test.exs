defmodule VetClinicWeb.Plugs.AwaitDemoDataTest do
  # Not async: the refresher runs under one name for the whole app.
  use VetClinicWeb.ConnCase, async: false

  alias VetClinic.Demo.Refresher

  setup %{conn: conn} do
    # The first requests of a run are slow enough to outlast the refresh.
    graphql(conn, "{ clinicTimeZone }")
    get(conn, "/")

    test_pid = self()

    refresh = fn ->
      Process.sleep(50)
      send(test_pid, :refresh_finished)
      {:ok, :refreshed}
    end

    start_supervised!({Refresher, refresh: refresh})
    :ok
  end

  test "API requests wait for the demo data", %{conn: conn} do
    assert %{"data" => _} = graphql(conn, "{ clinicTimeZone }")
    assert_received :refresh_finished
  end

  test "pages open without waiting", %{conn: conn} do
    get(conn, "/")
    refute_received :refresh_finished
  end
end
