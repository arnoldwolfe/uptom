defmodule Uptom.DataCase do
  @moduledoc """
  Shared ExUnit case template for database-backed tests using Ecto SQL Sandbox.
  """

  use ExUnit.CaseTemplate

  alias Ecto.Adapters.SQL.Sandbox

  using do
    quote do
      alias Uptom.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Uptom.DataCase
      import Uptom.Fixtures
    end
  end

  setup tags do
    Uptom.DataCase.setup_sandbox(tags)
    :ok
  end

  def setup_sandbox(tags) do
    pid = Sandbox.start_owner!(Uptom.Repo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)
  end

  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
