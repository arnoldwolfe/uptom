defmodule UptomWeb.RegistrationController do
  @moduledoc """
  Account registration controller using Argon2id password hashing.
  """

  use UptomWeb, :controller

  alias Uptom.Accounts
  alias Uptom.Accounts.User
  alias UptomWeb.UserAuth

  def new(conn, _params) do
    changeset = Accounts.change_user_registration(%User{})
    render(conn, :new, changeset: changeset)
  end

  def create(conn, %{"user" => user_params}) do
    case Accounts.register_user(user_params) do
      {:ok, user} ->
        UserAuth.log_in_user(conn, user)

      {:error, %Ecto.Changeset{} = changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:new, changeset: changeset)
    end
  end

  def create(conn, _params) do
    changeset = Accounts.change_user_registration(%User{})

    conn
    |> put_status(:bad_request)
    |> render(:new, changeset: changeset)
  end
end
