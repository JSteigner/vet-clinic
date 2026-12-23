defmodule VetClinic.Demo.Refresher do
  @moduledoc """
  Keeps a public demo's data fresh by calling `VetClinic.Demo.refresh/0`
  when the app starts, and again on the first API request after the clinic's
  day has changed. Nothing runs on a day without visitors.

  **It erases the clinic's data every day**, so the app starts it only when
  the `:demo_mode` config is on (`DEMO_MODE=true` in production).

  API requests wait for today's data with `await_today/1`, so nobody is sent
  yesterday's. The check at startup runs after `init/1`, so a database that's
  still waking up doesn't hold up the app. A database error is logged and
  tried again rather than raised: stale demo data shouldn't take the site
  down.

  Options: `:refresh` (the function to call) and `:retry_ms` (the pause
  after a failure, default 5 seconds).
  """

  use GenServer

  require Logger

  alias VetClinic.{Clinic, Demo}

  @retry_ms to_timeout(second: 5)

  # Fly pauses an idle database, and it takes 10-15 s to wake.
  @await_ms to_timeout(second: 20)

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Waits until today's data is loaded, loading it if the day has changed, for
  up to `timeout_ms` (default 20 seconds). Returns `:ok` either way, and at
  once when demo mode is off: old data is better than an error.
  """
  @spec await_today(timeout()) :: :ok
  def await_today(timeout_ms \\ @await_ms) do
    if GenServer.whereis(__MODULE__),
      do: GenServer.call(__MODULE__, :await_today, timeout_ms),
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
      checked_on: nil,
      retry_due?: false
    }

    {:ok, state, {:continue, :check}}
  end

  @impl true
  def handle_continue(:check, state), do: {:noreply, check(state)}

  # Requests are answered one at a time, so those that arrive during a
  # refresh are answered when it's done.
  @impl true
  def handle_call(:await_today, _from, state), do: {:reply, :ok, check(state)}

  @impl true
  def handle_info(:retry, state), do: {:noreply, check(%{state | retry_due?: false})}

  # After a failure only the retry tries again. Otherwise each waiting request
  # would start another slow attempt.
  defp check(%{retry_due?: true} = state), do: state

  # The database is only asked when the day has changed.
  defp check(%{checked_on: checked_on} = state) do
    today = Clinic.today()

    if checked_on == today,
      do: state,
      else: refresh(state, today)
  end

  # The database is a system boundary: it may be asleep or restarting, so
  # rescue that and try again.
  defp refresh(state, today) do
    {:ok, result} = state.refresh.()
    Logger.info("Demo data checked for #{today}: #{result}")
    %{state | checked_on: today}
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.warning(
        "Demo refresh failed (#{Exception.message(error)}), retrying in #{state.retry_ms} ms"
      )

      Process.send_after(self(), :retry, state.retry_ms)
      %{state | retry_due?: true}
  end
end
