defmodule VetClinic.Demo.Refresher do
  @moduledoc """
  Keeps a public demo's data fresh by calling `VetClinic.Demo.refresh/0`
  when the app starts and again when the clinic's day changes. Between them
  they cover a server that sleeps while idle and one that stays awake
  overnight.

  **It erases the clinic's data every day**, so the app starts it only when
  the `:demo_mode` config is on (`DEMO_MODE=true` in production).

  The check runs after `init/1`, so a database that's still waking up
  doesn't hold up the app. API requests wait for it with
  `await_first_check/1`, so the day's first visitor doesn't see yesterday's
  data. A database error is logged and tried again rather than raised: stale
  demo data shouldn't take the site down.

  Options: `:refresh` (the function to call) and `:retry_ms` (the pause
  after a failure, default 5 seconds).
  """

  use GenServer

  require Logger

  alias VetClinic.{Clinic, Demo}

  @check_interval_ms to_timeout(minute: 1)
  @retry_ms to_timeout(second: 5)

  # Fly pauses an idle database, and it takes 10-15 s to wake.
  @await_ms to_timeout(second: 20)

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Waits until the check at startup has finished, for up to `timeout_ms`
  (default 20 seconds). Returns `:ok` either way, and at once when demo mode
  is off: old data is better than an error.
  """
  @spec await_first_check(timeout()) :: :ok
  def await_first_check(timeout_ms \\ @await_ms) do
    if GenServer.whereis(__MODULE__),
      do: GenServer.call(__MODULE__, :await_first_check, timeout_ms),
      else: :ok
  catch
    :exit, _reason ->
      Logger.warning("Not waiting any longer for the demo data")
  end

  @impl true
  def init(opts) do
    state = %{
      refresh: Keyword.get(opts, :refresh, &Demo.refresh/0),
      retry_ms: Keyword.get(opts, :retry_ms, @retry_ms),
      checked_on: nil
    }

    {:ok, state, {:continue, :check}}
  end

  @impl true
  def handle_continue(:check, state), do: {:noreply, check(state)}

  # handle_continue runs before any call, so the first check is done by now.
  @impl true
  def handle_call(:await_first_check, _from, state), do: {:reply, :ok, state}

  @impl true
  def handle_info(:check, state), do: {:noreply, check(state)}

  # Compares dates every minute instead of setting a timer for midnight,
  # which would have to allow for daylight saving changes. The database is
  # only asked when the day has changed.
  defp check(%{checked_on: checked_on} = state) do
    today = Clinic.today()

    if checked_on == today do
      schedule_check(@check_interval_ms)
      state
    else
      refresh(state, today)
    end
  end

  # The database is a system boundary: it may be asleep or restarting, so
  # rescue that and try again.
  defp refresh(state, today) do
    {:ok, result} = state.refresh.()
    Logger.info("Demo data checked for #{today}: #{result}")
    schedule_check(@check_interval_ms)
    %{state | checked_on: today}
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.warning(
        "Demo refresh failed (#{Exception.message(error)}), retrying in #{state.retry_ms} ms"
      )

      schedule_check(state.retry_ms)
      state
  end

  defp schedule_check(delay_ms), do: Process.send_after(self(), :check, delay_ms)
end
