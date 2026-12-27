defmodule UptomWeb.UserAuth do
  @moduledoc """
  Session cookie authentication Plug and LiveView `on_mount` hook.

  Reuses verified session auth within a single dead HTTP render without caching
  revocation across connected WebSocket mounts.
  """

  use UptomWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias Phoenix.Component
  alias Phoenix.LiveView
  alias Uptom.Accounts
  alias Uptom.Scope

  def log_in_user(conn, user) do
    token = Accounts.generate_user_session_token(user)
    user_return_to = get_session(conn, :user_return_to)

    conn
    |> renew_session()
    |> put_session(:user_token, token)
    |> put_session(:live_socket_id, live_socket_id(token))
    |> redirect(to: user_return_to || ~p"/sites")
  end

  def log_out_user(conn) do
    user_token = get_session(conn, :user_token)
    if user_token, do: Accounts.delete_user_session_token(user_token)

    if live_socket_id = get_session(conn, :live_socket_id) do
      UptomWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> renew_session()
    |> redirect(to: ~p"/")
  end

  def fetch_current_scope(conn, _opts) do
    user_token = get_session(conn, :user_token)
    user = user_token && Accounts.get_user_by_session_token(user_token)
    assign(conn, :current_scope, Scope.for_user(user))
  end

  def require_authenticated_user(conn, _opts) do
    if conn.assigns[:current_scope] do
      conn
    else
      conn
      |> put_flash(:error, "Sign in to access monitored sites.")
      |> maybe_store_return_to()
      |> redirect(to: ~p"/login")
      |> halt()
    end
  end

  def redirect_if_user_is_authenticated(conn, _opts) do
    if conn.assigns[:current_scope] do
      conn
      |> redirect(to: ~p"/sites")
      |> halt()
    else
      conn
    end
  end

  def on_mount(:ensure_authenticated, _params, session, socket) do
    socket = mount_current_scope(socket, session)

    if socket.assigns.current_scope do
      {:cont, socket}
    else
      socket =
        socket
        |> LiveView.put_flash(:error, "Sign in to access monitored sites.")
        |> LiveView.redirect(to: ~p"/login")

      {:halt, socket}
    end
  end

  defp mount_current_scope(socket, session) do
    Component.assign_new(socket, :current_scope, fn ->
      user =
        case session["user_token"] do
          token when is_binary(token) -> Accounts.get_user_by_session_token(token)
          _ -> nil
        end

      Scope.for_user(user)
    end)
  end

  defp renew_session(conn) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
  end

  defp maybe_store_return_to(%{method: "GET"} = conn) do
    put_session(conn, :user_return_to, current_path(conn))
  end

  defp maybe_store_return_to(conn), do: conn

  defp live_socket_id(token) do
    digest = :crypto.hash(:sha256, token) |> Base.url_encode64(padding: false)
    "users_sessions:#{digest}"
  end
end
