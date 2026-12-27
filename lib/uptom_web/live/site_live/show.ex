defmodule UptomWeb.SiteLive.Show do
  @moduledoc """
  Site detail and bounded live ping stream backed by composite keyset pagination.
  """

  use UptomWeb, :live_view

  alias Uptom.Monitoring
  alias Uptom.Monitoring.Checker
  alias UptomWeb.Formatters

  @stream_limit 50

  @impl true
  def mount(%{"id" => site_id}, _session, socket) do
    scope = socket.assigns.current_scope

    case Monitoring.get_site(scope, site_id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "Site not found.")
         |> push_navigate(to: ~p"/sites")}

      site ->
        if connected?(socket) do
          Phoenix.PubSub.subscribe(Uptom.PubSub, Checker.topic(scope.user_id, site.id))
        end

        %{entries: pings, next_cursor: next_cursor} =
          Monitoring.list_site_pings(scope, site.id, limit: @stream_limit)

        socket =
          socket
          |> assign(:page_title, "#{site.name} — Uptom")
          |> assign(:site, site)
          |> assign(:next_cursor, next_cursor)
          |> assign(:ping_count, length(pings))
          |> stream(:pings, pings, limit: @stream_limit)

        {:ok, socket}
    end
  end

  @impl true
  def handle_event("load_more", _params, socket) do
    case socket.assigns.next_cursor do
      nil ->
        {:noreply, socket}

      cursor ->
        %{entries: pings, next_cursor: next_cursor} =
          Monitoring.list_site_pings(socket.assigns.current_scope, socket.assigns.site.id,
            limit: @stream_limit,
            cursor: cursor
          )

        socket =
          Enum.reduce(pings, socket, fn ping, acc ->
            stream_insert(acc, :pings, ping, at: -1)
          end)

        {:noreply,
         socket
         |> assign(:next_cursor, next_cursor)
         |> assign(:ping_count, socket.assigns.ping_count + length(pings))}
    end
  end

  @impl true
  def handle_info({:site_pinged, delta}, socket) do
    site = %{socket.assigns.site | up: delta.up, last_checked_at: delta.checked_at}

    live_ping = %{
      id: Uniq.UUID.uuid7(),
      success: delta.up,
      status_code: delta.status_code,
      latency_ms: delta.latency_ms,
      message: nil,
      started_at: delta.checked_at
    }

    {:noreply,
     socket
     |> assign(:site, site)
     |> assign(:ping_count, min(socket.assigns.ping_count + 1, @stream_limit))
     |> stream_insert(:pings, live_ping, at: 0, limit: @stream_limit)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.page eyebrow="Endpoint inspector" title={@site.name} subtitle={@site.url}>
      <:actions>
        <.link navigate={~p"/sites"} class="btn-secondary">Back to sites</.link>
      </:actions>

      <div class="status-ledger">
        <div class="ledger-cell">
          <span class="micro-label">Status</span>
          <% {label, badge_class} = Formatters.status_badge(@site.up) %>
          <span class={["status-badge", badge_class]}>{label}</span>
        </div>
        <div class="ledger-cell">
          <span class="micro-label">Interval</span>
          <span class="metric-value">{Formatters.format_frequency(@site.frequency)}</span>
        </div>
        <div class="ledger-cell">
          <span class="micro-label">Last check</span>
          <span class="mono-data">{Formatters.format_timestamp(@site.last_checked_at)}</span>
        </div>
      </div>

      <div class="table-wrap">
        <table class="data-table">
          <thead>
            <tr>
              <th>Checked at</th>
              <th>Outcome</th>
              <th>HTTP status</th>
              <th>Latency</th>
              <th>Note</th>
            </tr>
          </thead>
          <tbody id="site-pings" phx-update="stream">
            <tr :for={{dom_id, ping} <- @streams.pings} id={dom_id}>
              <td class="mono-data">{Formatters.format_timestamp(ping.started_at)}</td>
              <td>
                <% {label, badge_class} = Formatters.status_badge(ping.success) %>
                <span class={["status-badge", badge_class]}>{label}</span>
              </td>
              <td class="mono-data">{Formatters.format_status_code(ping.status_code)}</td>
              <td class="mono-data">{Formatters.format_latency(ping.latency_ms)}</td>
              <td class="body-copy">{ping.message || "—"}</td>
            </tr>
          </tbody>
        </table>
      </div>

      <div :if={@next_cursor} class="form-actions">
        <button type="button" phx-click="load_more" class="btn-secondary">Load older checks</button>
      </div>
    </.page>
    """
  end
end
