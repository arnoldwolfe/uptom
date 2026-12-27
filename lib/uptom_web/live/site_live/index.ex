defmodule UptomWeb.SiteLive.Index do
  @moduledoc """
  Real-time monitored sites dashboard with tenant-scoped PubSub updates and status ledger.
  """

  use UptomWeb, :live_view

  alias Uptom.Monitoring
  alias Uptom.Monitoring.{Checker, Frequency, Site}
  alias UptomWeb.Formatters

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    sites = Monitoring.list_sites(scope)
    site_ids = Enum.map(sites, & &1.id)
    latest_pings = Monitoring.latest_pings_for_sites(scope, site_ids)

    subscribed =
      if connected?(socket) do
        Enum.each(
          site_ids,
          &Phoenix.PubSub.subscribe(Uptom.PubSub, Checker.topic(scope.user_id, &1))
        )

        MapSet.new(site_ids)
      else
        MapSet.new()
      end

    socket =
      socket
      |> assign(:page_title, "Monitored Sites — Uptom")
      |> assign(:sites, sites)
      |> assign(:latest_pings, latest_pings)
      |> assign(:subscribed_ids, subscribed)
      |> assign(:frequencies, Frequency.allowed_values())
      |> assign(:editing_site, nil)
      |> assign(:form, nil)
      |> assign_ledger_counts(sites)

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(:editing_site, nil)
    |> assign(:form, nil)
  end

  defp apply_action(socket, :new, _params) do
    site = %Site{enabled: true, frequency: 300}
    changeset = Monitoring.change_site(site)

    socket
    |> assign(:editing_site, site)
    |> assign(:form, to_form(changeset))
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    case Monitoring.get_site(socket.assigns.current_scope, id) do
      nil ->
        socket
        |> put_flash(:error, "Site not found.")
        |> push_patch(to: ~p"/sites")

      site ->
        changeset = Monitoring.change_site(site)

        socket
        |> assign(:editing_site, site)
        |> assign(:form, to_form(changeset))
    end
  end

  @impl true
  def handle_event("validate", %{"site" => site_params}, socket) do
    site = socket.assigns.editing_site || %Site{enabled: true, frequency: 300}

    changeset =
      site
      |> Monitoring.change_site(site_params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  def handle_event("save", %{"site" => site_params}, socket) do
    save_site(socket, socket.assigns.live_action, site_params)
  end

  def handle_event("delete", %{"site-id" => site_id}, socket) do
    scope = socket.assigns.current_scope

    case Monitoring.get_site(scope, site_id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Site was already removed.")}

      site ->
        {:ok, _} = Monitoring.delete_site(scope, site)

        if connected?(socket) do
          Phoenix.PubSub.unsubscribe(Uptom.PubSub, Checker.topic(scope.user_id, site.id))
        end

        sites = Enum.reject(socket.assigns.sites, &(&1.id == site.id))

        {:noreply,
         socket
         |> assign(:sites, sites)
         |> assign(:subscribed_ids, MapSet.delete(socket.assigns.subscribed_ids, site.id))
         |> assign_ledger_counts(sites)
         |> put_flash(:info, "Removed #{site.name}.")}
    end
  end

  @impl true
  def handle_info({:site_pinged, delta}, socket) do
    sites =
      Enum.map(socket.assigns.sites, fn site ->
        if site.id == delta.site_id do
          %{site | up: delta.up, last_checked_at: delta.checked_at}
        else
          site
        end
      end)

    latest_pings = Map.put(socket.assigns.latest_pings, delta.site_id, delta)

    {:noreply,
     socket
     |> assign(:sites, sites)
     |> assign(:latest_pings, latest_pings)
     |> assign_ledger_counts(sites)}
  end

  defp save_site(socket, :new, site_params) do
    scope = socket.assigns.current_scope

    case Monitoring.create_site(scope, site_params) do
      {:ok, site} ->
        socket = maybe_subscribe(socket, scope.user_id, site.id)
        sites = socket.assigns.sites ++ [site]

        {:noreply,
         socket
         |> assign(:sites, sites)
         |> assign_ledger_counts(sites)
         |> put_flash(:info, "Monitoring started for #{site.name}.")
         |> push_patch(to: ~p"/sites")}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  defp save_site(socket, :edit, site_params) do
    scope = socket.assigns.current_scope
    site = socket.assigns.editing_site

    case Monitoring.update_site(scope, site, site_params) do
      {:ok, updated} ->
        sites = replace_site(socket.assigns.sites, updated)

        {:noreply,
         socket
         |> assign(:sites, sites)
         |> assign_ledger_counts(sites)
         |> put_flash(:info, "Updated #{updated.name}.")
         |> push_patch(to: ~p"/sites")}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  defp replace_site(sites, updated) do
    Enum.map(sites, fn item ->
      if item.id == updated.id, do: updated, else: item
    end)
  end

  defp maybe_subscribe(socket, user_id, site_id) do
    if connected?(socket) and not MapSet.member?(socket.assigns.subscribed_ids, site_id) do
      Phoenix.PubSub.subscribe(Uptom.PubSub, Checker.topic(user_id, site_id))
      assign(socket, :subscribed_ids, MapSet.put(socket.assigns.subscribed_ids, site_id))
    else
      socket
    end
  end

  defp assign_ledger_counts(socket, sites) do
    {up, down, pending} =
      Enum.reduce(sites, {0, 0, 0}, fn site, {u, d, p} ->
        case site.up do
          true -> {u + 1, d, p}
          false -> {u, d + 1, p}
          nil -> {u, d, p + 1}
        end
      end)

    socket
    |> assign(:total_count, length(sites))
    |> assign(:up_count, up)
    |> assign(:down_count, down)
    |> assign(:pending_count, pending)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.page
      eyebrow="Monitoring ledger"
      title="Monitored sites"
      subtitle="Live status across your configured HTTP endpoints."
    >
      <:actions>
        <.link patch={~p"/sites/new"} class="btn-primary">Add site</.link>
      </:actions>

      <div class="status-ledger" role="region" aria-label="Status summary">
        <div class="ledger-cell">
          <span class="micro-label">Total</span>
          <span class="metric-value">{@total_count}</span>
        </div>
        <div class="ledger-cell">
          <span class="micro-label">Up</span>
          <span class="metric-value metric-up">{@up_count}</span>
        </div>
        <div class="ledger-cell">
          <span class="micro-label">Down</span>
          <span class="metric-value metric-down">{@down_count}</span>
        </div>
        <div class="ledger-cell">
          <span class="micro-label">Pending</span>
          <span class="metric-value">{@pending_count}</span>
        </div>
      </div>

      <section :if={@form} class="panel form-panel">
        <h2 class="section-title">{if @live_action == :new, do: "Add site", else: "Edit site"}</h2>
        <.form for={@form} phx-change="validate" phx-submit="save" class="stack-form">
          <label class="field-label">
            <span class="micro-label">Name</span>
            <input
              type="text"
              name="site[name]"
              value={@form[:name].value}
              required
              class="field-input"
            />
            <.field_errors errors={@form[:name].errors} />
          </label>
          <label class="field-label">
            <span class="micro-label">URL</span>
            <input
              type="url"
              name="site[url]"
              value={@form[:url].value}
              required
              placeholder="https://example.com"
              class="field-input mono-data"
            />
            <.field_errors errors={@form[:url].errors} />
          </label>
          <label class="field-label">
            <span class="micro-label">Check interval</span>
            <select name="site[frequency]" class="field-input">
              <option
                :for={freq <- @frequencies}
                value={freq}
                selected={to_string(@form[:frequency].value) == to_string(freq)}
              >
                {Formatters.format_frequency(freq)}
              </option>
            </select>
            <.field_errors errors={@form[:frequency].errors} />
          </label>
          <label class="checkbox-label">
            <input type="hidden" name="site[enabled]" value="false" />
            <input
              type="checkbox"
              name="site[enabled]"
              value="true"
              checked={@form[:enabled].value in [true, "true"]}
            />
            <span>Enabled</span>
          </label>
          <div class="form-actions">
            <button type="submit" class="btn-primary">Save site</button>
            <.link patch={~p"/sites"} class="btn-secondary">Cancel</.link>
          </div>
        </.form>
      </section>

      <%= if @sites == [] do %>
        <div class="panel empty-state">
          <p class="body-copy">No sites are configured for this account.</p>
          <.link patch={~p"/sites/new"} class="btn-primary">Add first site</.link>
        </div>
      <% else %>
        <div class="table-wrap">
          <table class="data-table">
            <thead>
              <tr>
                <th>Site</th>
                <th>Status</th>
                <th>Interval</th>
                <th>Latency</th>
                <th>Last check</th>
                <th>Actions</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={site <- @sites} id={"site-#{site.id}"}>
                <td>
                  <.link navigate={~p"/sites/#{site.id}"} class="row-link">{site.name}</.link>
                  <div class="mono-data muted">{site.url}</div>
                </td>
                <td>
                  <% {label, badge_class} = Formatters.status_badge(site.up) %>
                  <span class={["status-badge", badge_class]}>{label}</span>
                </td>
                <td class="mono-data">{Formatters.format_frequency(site.frequency)}</td>
                <td class="mono-data">
                  {Formatters.format_latency(get_in(@latest_pings, [site.id, :latency_ms]))}
                </td>
                <td class="mono-data">{Formatters.format_timestamp(site.last_checked_at)}</td>
                <td class="row-actions">
                  <.link patch={~p"/sites/#{site.id}/edit"} class="nav-link">Edit</.link>
                  <button
                    type="button"
                    phx-click="delete"
                    phx-value-site-id={site.id}
                    class="btn-danger-ghost"
                  >
                    Delete
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      <% end %>
    </.page>
    """
  end
end
