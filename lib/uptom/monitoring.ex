defmodule Uptom.Monitoring do
  @moduledoc """
  Tenant-scoped domain context for monitored sites, ping history, and watchdog queries.

  Every tenant-facing function requires `%Uptom.Scope{}` as its first argument.
  """

  import Ecto.Query

  alias Uptom.Monitoring.{CheckSupervisor, Site, SiteInfo, SitePing}
  alias Uptom.{Repo, Scope}

  @default_page_limit 50
  @max_page_limit 200
  @default_prune_batch 1_000

  @doc """
  Lists sites owned by the scoped user with an explicit upper bound.
  """
  def list_sites(%Scope{user_id: user_id}, opts \\ []) do
    limit = opts |> Keyword.get(:limit, @default_page_limit) |> min(@max_page_limit)

    Site
    |> where([s], s.user_id == ^user_id)
    |> order_by([s], asc: s.inserted_at, asc: s.id)
    |> limit(^limit)
    |> Repo.all()
  end

  def get_site(%Scope{user_id: user_id}, id) when is_binary(id) do
    Repo.one(from s in Site, where: s.id == ^id and s.user_id == ^user_id)
  end

  def get_site!(%Scope{} = scope, id) when is_binary(id) do
    case get_site(scope, id) do
      nil -> raise Ecto.NoResultsError, queryable: Site
      site -> site
    end
  end

  def change_site(%Site{} = site, attrs \\ %{}, opts \\ []) do
    Site.changeset(site, attrs, opts)
  end

  def create_site(%Scope{user: user, user_id: user_id}, attrs, opts \\ []) do
    changeset =
      %Site{user_id: user_id}
      |> Site.changeset(attrs, Keyword.put_new(opts, :check_dns, false))

    with {:ok, site} <- Repo.insert(changeset) do
      sync_monitor(site, user.email, opts)
      {:ok, site}
    end
  end

  def update_site(
        %Scope{user: user, user_id: user_id},
        %Site{user_id: user_id} = site,
        attrs,
        opts \\ []
      ) do
    changeset = Site.changeset(site, attrs, Keyword.put_new(opts, :check_dns, false))

    with {:ok, updated} <- Repo.update(changeset) do
      sync_monitor(updated, user.email, opts)
      {:ok, updated}
    end
  end

  def delete_site(%Scope{user_id: user_id}, %Site{user_id: user_id} = site, opts \\ []) do
    with {:ok, deleted} <- Repo.delete(site) do
      if Keyword.get(opts, :sync_monitor, true) do
        CheckSupervisor.remove_site(deleted.id)
      end

      {:ok, deleted}
    end
  end

  @doc """
  Lists ping history for a site using composite keyset pagination `(started_at, id)`.
  """
  def list_site_pings(%Scope{user_id: user_id}, site_id, opts \\ []) when is_binary(site_id) do
    limit = opts |> Keyword.get(:limit, @default_page_limit) |> min(@max_page_limit)
    cursor = Keyword.get(opts, :cursor)

    base =
      from p in SitePing,
        join: s in Site,
        on: s.id == p.site_id and s.user_id == ^user_id,
        where: p.site_id == ^site_id,
        order_by: [desc: p.started_at, desc: p.id],
        limit: ^(limit + 1)

    query = apply_ping_cursor(base, cursor)
    rows = Repo.all(query)

    {page, next_cursor} =
      if length(rows) > limit do
        trimmed = Enum.take(rows, limit)
        last = List.last(trimmed)
        {trimmed, {last.started_at, last.id}}
      else
        {rows, nil}
      end

    %{entries: page, next_cursor: next_cursor}
  end

  @doc """
  Fetches the latest ping for each given site ID using a `CROSS JOIN LATERAL` lookup.
  Short-circuits empty site ID lists without touching PostgreSQL.
  """
  def latest_pings_for_sites(%Scope{}, []), do: %{}

  def latest_pings_for_sites(%Scope{user_id: user_id}, site_ids) when is_list(site_ids) do
    site_uuids =
      site_ids
      |> Enum.uniq()
      |> Enum.map(&Ecto.UUID.dump!/1)

    user_uuid = Ecto.UUID.dump!(user_id)

    %{rows: rows} =
      Repo.query!(
        """
        SELECT lp.id, lp.site_id, lp.success, lp.status_code, lp.latency_ms, lp.message, lp.started_at
        FROM unnest($1::uuid[]) AS req(site_id)
        JOIN sites s ON s.id = req.site_id AND s.user_id = $2::uuid
        CROSS JOIN LATERAL (
          SELECT p.id, p.site_id, p.success, p.status_code, p.latency_ms, p.message, p.started_at
          FROM site_pings p
          WHERE p.site_id = s.id
          ORDER BY p.started_at DESC, p.id DESC
          LIMIT 1
        ) lp
        """,
        [site_uuids, user_uuid]
      )

    Map.new(rows, fn [id, site_id, success, status_code, latency_ms, message, started_at] ->
      site_id_str = Ecto.UUID.load!(site_id)

      {site_id_str,
       %{
         id: Ecto.UUID.load!(id),
         site_id: site_id_str,
         success: success,
         status_code: status_code,
         latency_ms: latency_ms,
         message: message,
         started_at: started_at
       }}
    end)
  end

  @doc """
  Loads all enabled sites as compact `SiteInfo` projections in a single SQL query.
  """
  def list_enabled_site_infos(opts \\ []) do
    limit = Keyword.get(opts, :limit, 10_000)

    from(s in Site,
      join: u in assoc(s, :user),
      where: s.enabled == true,
      order_by: [asc: s.inserted_at, asc: s.id],
      limit: ^limit,
      select: %SiteInfo{
        id: s.id,
        user_id: s.user_id,
        name: s.name,
        url: s.url,
        frequency: s.frequency,
        email: u.email,
        last_checked_at: s.last_checked_at,
        up: s.up
      }
    )
    |> Repo.all()
  end

  @doc """
  Counts enabled sites whose last check fell behind `frequency + grace_seconds`.
  Uses `Repo.aggregate(:count)` backed by the partial index `sites_enabled_last_checked_idx`.
  """
  def count_overdue_sites(grace_seconds \\ 30)
      when is_integer(grace_seconds) and grace_seconds >= 0 do
    from(s in Site,
      where: s.enabled == true,
      where: not is_nil(s.last_checked_at),
      where:
        fragment(
          "(NOW() - make_interval(secs => ? + ?)) > ?",
          s.frequency,
          ^grace_seconds,
          s.last_checked_at
        )
    )
    |> Repo.aggregate(:count, :id)
  end

  @doc """
  Deletes ping rows older than `cutoff` in bounded batches to avoid long table locks.
  """
  def prune_pings_before(%DateTime{} = cutoff, opts \\ []) do
    batch_size = Keyword.get(opts, :batch_size, @default_prune_batch)
    do_prune_batches(cutoff, batch_size, 0)
  end

  defp do_prune_batches(cutoff, batch_size, acc) do
    ids_query =
      from(p in SitePing,
        where: p.started_at < ^cutoff,
        order_by: [asc: p.started_at],
        limit: ^batch_size,
        select: p.id
      )

    {deleted, _} = Repo.delete_all(from p in SitePing, where: p.id in subquery(ids_query))

    if deleted < batch_size do
      acc + deleted
    else
      do_prune_batches(cutoff, batch_size, acc + deleted)
    end
  end

  defp apply_ping_cursor(query, nil), do: query

  defp apply_ping_cursor(query, {%DateTime{} = started_at, id}) when is_binary(id) do
    where(
      query,
      [p],
      p.started_at < ^started_at or (p.started_at == ^started_at and p.id < ^id)
    )
  end

  defp sync_monitor(site, email, opts) do
    if Keyword.get(opts, :sync_monitor, true) and
         Application.get_env(:uptom, :start_monitoring, true) do
      if site.enabled do
        CheckSupervisor.add_or_update_site(SiteInfo.from_site(site, email))
      else
        CheckSupervisor.remove_site(site.id)
      end
    end
  end
end
