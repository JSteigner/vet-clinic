defmodule VetClinicWeb.Router do
  @moduledoc """
  Routes for the GraphQL API. Queries and mutations are served at
  `/api/graphql`; subscriptions go over the `/socket` websocket. In dev,
  the GraphiQL explorer is at `/api/graphiql`. The React app's pages are
  served `index.html` by `VetClinicWeb.SpaController`.
  """

  use VetClinicWeb, :router

  alias VetClinicWeb.Plugs.AwaitDemoData
  alias VetClinicWeb.Schema

  pipeline :api do
    plug :accepts, ["json"]
    plug AwaitDemoData
  end

  scope "/api" do
    pipe_through :api

    forward "/graphql", Absinthe.Plug, schema: Schema
  end

  # GraphiQL serves an HTML page, so it skips the JSON-only :api pipeline.
  if Application.compile_env(:vet_clinic, :dev_routes) do
    scope "/api" do
      forward "/graphiql", Absinthe.Plug.GraphiQL,
        schema: Schema,
        socket: VetClinicWeb.UserSocket,
        interface: :simple
    end
  end

  # The React app's pages, one route each, matching the routes in
  # frontend/src/App.tsx: a refresh or shared link reaches Phoenix and gets
  # index.html. A new frontend page needs its route here too. Anything else
  # (an unknown page, /api/..., a missing /assets/... file) stays a 404.
  scope "/", VetClinicWeb do
    get "/", SpaController, :index
    get "/owners", SpaController, :index
    get "/owners/:id", SpaController, :index
    get "/pets/:id", SpaController, :index
    get "/vets", SpaController, :index
    get "/vets/:id", SpaController, :index
    get "/appointments/new", SpaController, :index
    get "/appointments/:id", SpaController, :index
    get "/search", SpaController, :index
  end
end
