# Script for populating the development database.
# Run with: `mix run priv/repo/seeds.exs`
# Keep seeds idempotent so repeated runs do not fail.

alias Uptom.{Accounts, Monitoring, Scope}

email = "operator@uptom.local"

user =
  case Accounts.get_user_by_email(email) do
    nil ->
      {:ok, created} =
        Accounts.register_user(%{
          name: "Operator",
          email: email,
          password: "development-only-password-123"
        })

      created

    existing ->
      existing
  end

scope = Scope.for_user(user)

if Monitoring.list_sites(scope) == [] do
  {:ok, _} =
    Monitoring.create_site(
      scope,
      %{name: "Example", url: "https://example.com", frequency: 300, enabled: true},
      sync_monitor: false
    )
end
