defmodule Uptom.AccountsTest do
  use Uptom.DataCase, async: true

  alias Uptom.Accounts
  alias Uptom.Accounts.{User, UserToken}

  test "registers with Argon2id hash, enforces explicit public view, and authenticates" do
    email = unique_email()

    {:ok, user} =
      Accounts.register_user(%{
        name: "Ada",
        email: "  #{String.upcase(email)} ",
        password: "correct-horse-battery-staple"
      })

    assert user.email == email
    assert String.starts_with?(user.password_hash, "$argon2id$")

    public = User.to_public(user)
    assert public.email == email
    refute Map.has_key?(public, :password_hash)

    ip = "198.51.100.#{System.unique_integer([:positive]) |> rem(200) |> Kernel.+(1)}"
    assert {:ok, authed} = Accounts.authenticate_user(email, "correct-horse-battery-staple", ip)
    assert authed.id == user.id

    assert {:error, :invalid_credentials} =
             Accounts.authenticate_user(email, "wrong-password-123", ip)

    assert {:error, :invalid_credentials} =
             Accounts.authenticate_user("missing@example.com", "wrong-password-123", ip)
  end

  test "stores only SHA-256 session token digests and revokes cleanly" do
    user = user_fixture()
    raw_token = Accounts.generate_user_session_token(user)

    stored = Repo.get_by!(UserToken, user_id: user.id, context: "session")
    assert stored.token_hash == :crypto.hash(:sha256, raw_token)
    assert stored.token_hash != raw_token

    assert %User{id: user_id} = Accounts.get_user_by_session_token(raw_token)
    assert user_id == user.id

    assert :ok = Accounts.delete_user_session_token(raw_token)
    assert Accounts.get_user_by_session_token(raw_token) == nil
  end
end
