defmodule VetClinic.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        VetClinicWeb.Telemetry,
        VetClinic.Repo,
        {DNSCluster, query: Application.get_env(:vet_clinic, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: VetClinic.PubSub}
      ] ++
        demo_children() ++
        [
          # Start to serve requests, typically the last entry
          VetClinicWeb.Endpoint,
          # Pushes subscription results; needs the endpoint running first.
          {Absinthe.Subscription, VetClinicWeb.Endpoint}
        ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: VetClinic.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    VetClinicWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  # Before the endpoint, so the refresh is first in line for the database.
  defp demo_children do
    if Application.get_env(:vet_clinic, :demo_mode, false),
      do: [VetClinic.Demo.Refresher],
      else: []
  end
end
