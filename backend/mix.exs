defmodule VetClinic.MixProject do
  use Mix.Project

  def project do
    [
      app: :vet_clinic,
      version: "0.1.0",
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      listeners: [Phoenix.CodeReloader],
      dialyzer: dialyzer(),
      test_coverage: [tool: ExCoveralls]
    ]
  end

  # PLTs are cached in priv/plts (git-ignored) so they're only built once.
  defp dialyzer do
    [
      plt_local_path: "priv/plts",
      plt_core_path: "priv/plts",
      plt_add_apps: [:mix, :ex_unit],
      flags: [:unmatched_returns, :error_handling],
      # Known false positives (an Ecto.Multi + OTP 29 opaque-type issue);
      # each entry in the file explains why it's there.
      ignore_warnings: ".dialyzer_ignore.exs",
      list_unused_filters: true
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {VetClinic.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [
        precommit: :test,
        "precommit.code": :test,
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.html": :test
      ]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:phoenix, "~> 1.8.16"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.2.0"},
      {:bandit, "~> 1.5"},
      {:absinthe, "~> 1.7"},
      {:absinthe_plug, "~> 1.5"},
      {:absinthe_phoenix, "~> 2.0"},
      {:dataloader, "~> 2.0"},
      {:cors_plug, "~> 3.0"},
      {:tz, "~> 0.28"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:excoveralls, "~> 0.18", only: :test},
      {:faker, "~> 0.18", only: :test}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      # Builds the React app into priv/static and starts Phoenix, which then
      # serves the app and the API on http://localhost:4000, as in production
      # (no hot reload). The copied files are git-ignored; the Docker image
      # builds its own.
      "phx.server.built": ["frontend.build", "phx.server"],
      "frontend.build": [
        "cmd --cd ../frontend npm run build",
        "cmd rm -rf priv/static/index.html priv/static/favicon.svg priv/static/assets",
        "cmd cp -R ../frontend/dist/. priv/static"
      ],
      precommit: [
        # Fails on retired Hex packages and ones with security advisories.
        # Run through cmd: hex.audit lives in the Hex archive, which an alias
        # can't load as a task; cmd still stops the alias if it fails.
        "cmd mix hex.audit",
        "precommit.code"
      ],
      # Everything in precommit but the audit, which needs the network: for
      # demos or offline. Not a substitute for precommit before finishing.
      "precommit.code": [
        "compile --warnings-as-errors",
        # No compile-time dependency on a module that has dependencies of its
        # own, so one edit can't recompile a chain of files (cycles included).
        "xref graph --label compile-connected --fail-above 0",
        # Fails on unused entries in mix.lock instead of quietly removing them.
        "deps.unlock --check-unused",
        "format",
        "credo --strict",
        "dialyzer",
        "ecto.create --quiet",
        "ecto.migrate --quiet",
        # Last: a failing test doesn't stop the alias (mix test only sets the
        # exit code at shutdown), so its result must be the final output.
        "coveralls"
      ]
    ]
  end
end
