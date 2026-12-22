defmodule VetClinic.Demo.Refresher do
  @moduledoc """
  Keeps a public demo's data fresh by calling `VetClinic.Demo.refresh/0`
  when the app starts and again when the clinic's day changes. Between them
  they cover a server that sleeps while idle and one that stays awake
  overnight.

  **It erases the clinic's data every day**, so the app starts it only when
  the `:demo_mode` config is on (`DEMO_MODE=true` in production).

  The check runs after `init/1`, so a database that's still waking up
  doesn't hold up the app. A database error is logged and tried again
  rather than raised: stale demo data shouldn't take the site down.

  Options: `:refresh` (the function to call) and `:retry_ms` (the pause
  after a failure, default 5 seconds).
  """

  use GenServer

  require Logger

  alias VetClinic.{Clinic, Demo}

  @check_interval_ms to_timeout(minute: 1)
  @retry_ms to_timeout(second: 5)

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts)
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
