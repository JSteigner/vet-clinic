defmodule VetClinicWeb.Plugs.AwaitDemoData do
  @moduledoc """
  Holds an API request until a public demo has today's data. The first
  request of a new day starts the reset. Without demo mode it does nothing.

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
