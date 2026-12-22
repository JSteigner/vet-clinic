defmodule VetClinicWeb.SubscriptionCase do
  @moduledoc """
  Test case for GraphQL subscriptions. Connects a `VetClinicWeb.UserSocket`
  and joins the Absinthe channel, so tests can `push_doc/3` subscriptions
  and mutations and `assert_push "subscription:data"`.

  Subscription results are resolved outside the test process, so these
  tests can't run async (the sandbox has to be shared).

  The setup lives in `using`, so it's compiled into each test module:
  Phoenix's `connect/2` reads `@endpoint` at compile time, and here that
  would make this module depend on the endpoint, and through it the whole
  app, at compile time (which `mix precommit`'s xref check fails on).
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      use Absinthe.Phoenix.SubscriptionTest, schema: VetClinicWeb.Schema

      import Phoenix.ChannelTest
      import VetClinic.Fixtures

      @endpoint VetClinicWeb.Endpoint

      setup tags do
        VetClinic.DataCase.setup_sandbox(tags)

        {:ok, socket} = connect(VetClinicWeb.UserSocket, %{})
        {:ok, socket} = Absinthe.Phoenix.SubscriptionTest.join_absinthe(socket)

        {:ok, socket: socket}
      end
    end
  end
end
