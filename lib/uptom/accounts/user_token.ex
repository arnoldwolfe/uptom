defmodule Uptom.Accounts.UserToken do
  @moduledoc """
  Hashed random session tokens using SHA-256 over 32 random bytes.
  """

  use Uptom.Schema

  import Ecto.Query

  alias Uptom.Accounts.User

  @rand_size 32
  @session_validity_days 14

  schema "user_tokens" do
    field :token_hash, :binary, redact: true
    field :context, :string
    belongs_to :user, User

    timestamps(updated_at: false)
  end

  @doc """
  Generates a random session token and returns `{raw_token, %UserToken{}}`.
  Only the SHA-256 digest is persisted.
  """
  def build_session_token(%User{id: user_id}) do
    raw_token = :crypto.strong_rand_bytes(@rand_size)
    token_hash = hash_token(raw_token)
    {raw_token, %__MODULE__{token_hash: token_hash, context: "session", user_id: user_id}}
  end

  @doc """
  Builds a query returning the user associated with a valid session token.
  """
  def verify_session_token_query(raw_token) when is_binary(raw_token) do
    token_hash = hash_token(raw_token)

    from t in __MODULE__,
      join: u in assoc(t, :user),
      where: t.context == "session" and t.token_hash == ^token_hash,
      where: t.inserted_at > ago(@session_validity_days, "day"),
      select: u
  end

  @doc """
  Builds a query targeting a session token row for deletion.
  """
  def by_session_token_query(raw_token) when is_binary(raw_token) do
    token_hash = hash_token(raw_token)
    from t in __MODULE__, where: t.context == "session" and t.token_hash == ^token_hash
  end

  def hash_token(raw_token) when is_binary(raw_token) do
    :crypto.hash(:sha256, raw_token)
  end
end
