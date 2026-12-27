defmodule UptomWeb.SessionController do
  @moduledoc """
  Rate-limited login and logout controller.
  """

  use UptomWeb, :controller

  alias Uptom.Accounts
  alias UptomWeb.UserAuth

  def new(conn, _params) do
    render(conn, :new, error_message: nil)
  end

  def create(conn, %{"session" => %{"email" => email, "password" => password}}) do
    ip_key = conn.remote_ip |> :inet.ntoa() |> List.to_string()

    case Accounts.authenticate_user(email, password, ip_key) do
      {:ok, user} ->
        UserAuth.log_in_user(conn, user)

      {:error, :rate_limited, retry_after_ms} ->
        retry_sec = max(div(retry_after_ms + 999, 1_000), 1)

        conn
        |> put_status(:too_many_requests)
        |> render(:new,
          error_message: "Too many sign-in attempts. Wait #{retry_sec} s and try again."
        )

      {:error, :invalid_credentials} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:new, error_message: "Email or password did not match.")
    end
  end

  def create(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> render(:new, error_message: "Enter both email and password.")
  end

  def delete(conn, _params) do
    UserAuth.log_out_user(conn)
  end
end
