defmodule UptomWeb.ConnCase do
  @moduledoc """
  Shared ExUnit case template for HTTP controller and LiveView tests.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      @endpoint UptomWeb.Endpoint

      use UptomWeb, :verified_routes

      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import Uptom.Fixtures
      import UptomWeb.ConnCase
    end
  end

  setup tags do
    Uptom.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  def register_and_log_in_user(%{conn: conn}) do
    user = Uptom.Fixtures.user_fixture()
    %{conn: log_in_user(conn, user), user: user, scope: Uptom.Scope.for_user(user)}
  end

  def log_in_user(conn, user) do
    token = Uptom.Accounts.generate_user_session_token(user)

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:user_token, token)
  end
end
