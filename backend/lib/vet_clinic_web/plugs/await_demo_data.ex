defmodule VetClinicWeb.Plugs.AwaitDemoData do
  @moduledoc """
  Holds an API request until a public demo's daily data reset has finished,
  so nobody is sent yesterday's data. Without demo mode it does nothing.

  Only the API waits: pages open at once and can say that they're loading.
  """

  @behaviour Plug

  alias Plug.Conn

  alias VetClinic.Clinic

  @impl true
  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @impl true
  @spec call(Conn.t(), keyword()) :: Conn.t()
  def call(conn, _opts) do
    :ok = Clinic.await_demo_data()
    conn
  end
end
