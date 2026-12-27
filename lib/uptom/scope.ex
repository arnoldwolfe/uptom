defmodule Uptom.Scope do
  @moduledoc """
  Tenant request scope passed as the first argument to public domain context functions.
  """

  alias Uptom.Accounts.User

  @enforce_keys [:user, :user_id]
  defstruct [:user, :user_id]

  def for_user(%User{id: user_id} = user) when is_binary(user_id) do
    %__MODULE__{user: user, user_id: user_id}
  end

  def for_user(nil), do: nil
end
