defmodule Uptom.Monitoring.SitePing do
  @moduledoc """
  Append-only ping execution record bounded by `Uptom.Workers.PingPrunerWorker`.
  """

  use Uptom.Schema

  import Ecto.Changeset

  alias Uptom.Monitoring.Site

  schema "site_pings" do
    field :success, :boolean, default: false
    field :status_code, :integer
    field :latency_ms, :integer
    field :message, :string
    field :started_at, :utc_datetime_usec

    belongs_to :site, Site

    timestamps(updated_at: false)
  end

  def changeset(ping, attrs) do
    ping
    |> cast(attrs, [:site_id, :started_at, :success, :status_code, :latency_ms, :message])
    |> validate_required([:site_id, :started_at, :success])
    |> validate_length(:message, max: 500)
    |> validate_number(:latency_ms, greater_than_or_equal_to: 0)
  end
end
