defmodule Uptom.Accounts.User do
  @moduledoc """
  Account schema storing Argon2id password hashes.

  Never derives a JSON encoder so `password_hash` cannot leak through serialization.
  """

  use Uptom.Schema

  import Ecto.Changeset

  alias Uptom.Monitoring.Site

  schema "users" do
    field :name, :string
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :password_hash, :string, redact: true

    has_many :sites, Site

    timestamps()
  end

  @doc """
  Returns an explicit public representation with no credential fields.
  """
  def to_public(%__MODULE__{} = user) do
    %{
      id: user.id,
      name: user.name,
      email: user.email,
      inserted_at: user.inserted_at
    }
  end

  @doc """
  Builds a registration changeset and hashes the password with Argon2id.
  """
  def registration_changeset(user, attrs) do
    user
    |> cast(attrs, [:name, :email, :password])
    |> validate_required([:name, :email, :password])
    |> update_change(:name, &String.trim/1)
    |> update_change(:email, fn email -> email |> String.trim() |> String.downcase() end)
    |> validate_length(:name, min: 1, max: 120)
    |> validate_length(:email, min: 3, max: 160)
    |> validate_format(:email, ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/,
      message: "must be a valid email address"
    )
    |> validate_length(:password, min: 12, max: 128)
    |> unique_constraint(:email, name: :users_lower_email_index)
    |> hash_password()
  end

  @doc """
  Verifies a plaintext password against the user's Argon2id hash.
  Runs `Argon2.no_user_verify/0` when no user is present to prevent timing leaks.
  """
  def valid_password?(%__MODULE__{password_hash: hash}, password)
      when is_binary(hash) and byte_size(password) > 0 do
    Argon2.verify_pass(password, hash)
  end

  def valid_password?(_, _) do
    Argon2.no_user_verify()
    false
  end

  defp hash_password(changeset) do
    password = get_change(changeset, :password)

    if changeset.valid? and is_binary(password) do
      changeset
      |> put_change(:password_hash, Argon2.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end
end
