defmodule Uptom.Monitoring.Checker do
  @moduledoc """
  Executes a site check, persists the ping and site status in one database transaction,
  and broadcasts a slim delta on a tenant-scoped PubSub topic after commit.
  """

  import Ecto.Query

  alias Ecto.Multi
  alias Uptom.Monitoring.{Site, SiteInfo, SitePing, SmartPinger}
  alias Uptom.Repo

  @doc """
  Returns the tenant-scoped PubSub topic for a site.
  """
  def topic(user_id, site_id) when is_binary(user_id) and is_binary(site_id) do
    "tenant:#{user_id}:site:#{site_id}"
  end

  @doc """
  Runs a check for `site_info`, atomically writes the ping and site state, and broadcasts
  the result only after the transaction commits.
  """
  def check(%SiteInfo{} = site_info, opts \\ []) do
    started_at = DateTime.utc_now()
    ping_fun = Keyword.get(opts, :smart_pinger, &SmartPinger.ping/2)
    {outcome, details} = result = ping_fun.(site_info.url, opts)

    case outcome do
      :error ->
        result

      status when status in [:up, :down] ->
        case persist_check(site_info.id, started_at, status, details) do
          {:ok, %{ping: ping}} ->
            broadcast_after_commit(site_info, ping, status)
            result

          {:error, _step, reason, _changes} ->
            {:error,
             %{
               message: "persist_failed:#{inspect(reason)}",
               latency_ms: Map.get(details, :latency_ms, 0)
             }}
        end
    end
  end

  defp persist_check(site_id, started_at, outcome, details) do
    up = outcome == :up

    ping_changeset =
      SitePing.changeset(%SitePing{}, %{
        site_id: site_id,
        started_at: started_at,
        success: up,
        status_code: Map.get(details, :status_code),
        latency_ms: Map.get(details, :latency_ms),
        message: Map.get(details, :message)
      })

    Multi.new()
    |> Multi.insert(:ping, ping_changeset)
    |> Multi.update_all(
      :site_status,
      from(s in Site, where: s.id == ^site_id),
      set: [up: up, last_checked_at: started_at, updated_at: started_at]
    )
    |> Repo.transaction()
  end

  defp broadcast_after_commit(%SiteInfo{id: site_id, user_id: user_id}, ping, outcome) do
    delta = %{
      site_id: site_id,
      up: outcome == :up,
      status_code: ping.status_code,
      latency_ms: ping.latency_ms,
      checked_at: ping.started_at
    }

    Phoenix.PubSub.broadcast(Uptom.PubSub, topic(user_id, site_id), {:site_pinged, delta})
  end
end
