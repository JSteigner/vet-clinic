defmodule VetClinicWeb.SpaController do
  @moduledoc """
  Serves the React app's `index.html` for the frontend's page routes, so a
  refresh or a shared link like `/owners/5` loads the app, and React Router
  takes it from there.

  The frontend build (`frontend/dist/`) is copied into `priv/static/` in the
  Docker image. Without it (dev and test, where Vite serves the app), every
  page route is a 404 that says to build the frontend.

  The file's path can be overridden with `config :vet_clinic,
  VetClinicWeb.SpaController, index_path: "..."` (used by the tests).
  """

  use VetClinicWeb, :controller

  alias Plug.Conn

  @missing_build """
  The frontend isn't built. Run `npm run build` in frontend/ and copy dist/ \
  into backend/priv/static/, or use the Vite dev server at http://localhost:5173.
  """

  @doc """
  Sends `index.html`, or a 404 when the frontend isn't built.
  """
  @spec index(Conn.t(), map()) :: Conn.t()
  def index(conn, _params) do
    path = index_path()

    if File.regular?(path) do
      conn
      |> put_resp_content_type("text/html")
      # The hashed assets can be cached forever, but index.html must be
      # fetched again after each deploy to pick up their new names.
      |> put_resp_header("cache-control", "no-cache")
      |> send_file(200, path)
    else
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(404, @missing_build)
    end
  end

  defp index_path do
    :vet_clinic
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get_lazy(:index_path, fn ->
      Application.app_dir(:vet_clinic, "priv/static/index.html")
    end)
  end
end
