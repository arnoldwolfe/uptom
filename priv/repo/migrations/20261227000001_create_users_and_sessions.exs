defmodule Uptom.Repo.Migrations.CreateUsersAndSessions do
  use Ecto.Migration

  def change do
    create table(:users, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :name, :string, null: false
      add :email, :string, null: false
      add :password_hash, :string, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:users, ["lower(email)"], name: :users_lower_email_index)

    create table(:user_tokens, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :user_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false
      add :context, :string, null: false

      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:user_tokens, [:context, :token_hash])
    create index(:user_tokens, [:user_id])
  end
end
