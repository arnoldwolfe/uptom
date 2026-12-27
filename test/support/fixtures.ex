defmodule Uptom.Fixtures do
  @moduledoc """
  Test data builders for users, scopes, sites, and ping rows.
  """

  alias Uptom.{Accounts, Monitoring, Repo, Scope}
  alias Uptom.Monitoring.SitePing

  def unique_email do
    "user-#{System.unique_integer([:positive, :monotonic])}@example.com"
  end

  def user_fixture(attrs \\ %{}) do
    params =
      Enum.into(attrs, %{
        name: "Test Operator",
        email: unique_email(),
        password: "valid-test-password-123"
      })

    {:ok, user} = Accounts.register_user(params)
    user
  end

  def scope_fixture(user \\ nil) do
    Scope.for_user(user || user_fixture())
  end

  def site_fixture(%Scope{} = scope, attrs \\ %{}) do
    params =
      Enum.into(attrs, %{
        name: "Example API",
        url: "https://example.com/health",
        frequency: 300,
        enabled: true
      })

    {:ok, site} = Monitoring.create_site(scope, params, sync_monitor: false)
    site
  end

  def site_ping_fixture(site, attrs \\ %{}) do
    params =
      Enum.into(attrs, %{
        site_id: site.id,
        started_at: DateTime.utc_now(),
        success: true,
        status_code: 200,
        latency_ms: 42
      })

    %SitePing{}
    |> SitePing.changeset(params)
    |> Repo.insert!()
  end
end
