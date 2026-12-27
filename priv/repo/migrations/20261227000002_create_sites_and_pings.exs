defmodule Uptom.Repo.Migrations.CreateSitesAndPings do
  use Ecto.Migration

  def change do
    create table(:sites, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :user_id, references(:users, type: :uuid, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :url, :string, null: false
      add :frequency, :integer, null: false
      add :enabled, :boolean, null: false, default: true
      add :up, :boolean
      add :last_checked_at, :utc_datetime_usec
      add :lock_version, :integer, null: false, default: 1

      timestamps(type: :utc_datetime_usec)
    end

    create index(:sites, [:user_id, :inserted_at])

    create index(:sites, [:last_checked_at],
             where: "enabled = true",
             name: :sites_enabled_last_checked_idx
           )

    create table(:site_pings, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :site_id, references(:sites, type: :uuid, on_delete: :delete_all), null: false
      add :success, :boolean, null: false, default: false
      add :status_code, :integer
      add :latency_ms, :integer
      add :message, :string
      add :started_at, :utc_datetime_usec, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create index(:site_pings, [:site_id, :started_at, :id],
             name: :site_pings_site_started_id_idx
           )

    create index(:site_pings, [:started_at], name: :site_pings_started_at_idx)
  end
end
