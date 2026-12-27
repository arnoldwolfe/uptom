defmodule Uptom.Accounts do
  @moduledoc """
  User registration, Argon2id authentication, and SHA-256 session token management.
  """

  import Ecto.Query

  alias Uptom.Accounts.{User, UserToken}
  alias Uptom.{RateLimiter, Repo}

  def change_user_registration(%User{} = user, attrs \\ %{}) do
    User.registration_changeset(user, attrs)
  end

  def register_user(attrs) do
    %User{}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
  end

  def get_user(id) when is_binary(id), do: Repo.get(User, id)

  def get_user_by_email(email) when is_binary(email) do
    normalized = email |> String.trim() |> String.downcase()
    Repo.one(from u in User, where: fragment("lower(?)", u.email) == ^normalized)
  end

  @doc """
  Authenticates a user with per-IP and per-account ETS rate limiting and Argon2id verification.
  """
  def authenticate_user(email, password, ip_key, opts \\ [])
      when is_binary(email) and is_binary(password) do
    normalized = email |> String.trim() |> String.downcase()

    case RateLimiter.check_login(ip_key, normalized, opts) do
      :ok ->
        verify_credentials(normalized, password)

      {:error, :rate_limited, retry_after_ms} ->
        {:error, :rate_limited, retry_after_ms}
    end
  end

  def generate_user_session_token(%User{} = user) do
    {raw_token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    raw_token
  end

  def get_user_by_session_token(raw_token) when is_binary(raw_token) do
    raw_token
    |> UserToken.verify_session_token_query()
    |> Repo.one()
  end

  def get_user_by_session_token(_), do: nil

  def delete_user_session_token(raw_token) when is_binary(raw_token) do
    Repo.delete_all(UserToken.by_session_token_query(raw_token))
    :ok
  end

  def delete_user_session_token(_), do: :ok

  defp verify_credentials(normalized_email, password) do
    user = get_user_by_email(normalized_email)

    if User.valid_password?(user, password) do
      {:ok, user}
    else
      {:error, :invalid_credentials}
    end
  end
end
