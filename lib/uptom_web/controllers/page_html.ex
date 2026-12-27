defmodule UptomWeb.PageHTML do
  @moduledoc """
  Landing page HTML template.
  """

  use UptomWeb, :html

  def index(assigns) do
    ~H"""
    <.page
      eyebrow="Website uptime monitoring"
      title="Monitor endpoints with per-site OTP supervision."
      subtitle="Uptom runs one isolated actor per site, verifies transport errors before alerting, and streams status changes in real time."
    >
      <:actions>
        <a href={~p"/register"} class="btn-primary">Create account</a>
        <a href={~p"/login"} class="btn-secondary">Sign in</a>
      </:actions>
      <div class="feature-grid">
        <article class="panel">
          <p class="micro-label">Isolation</p>
          <p class="body-copy">
            Each monitored URL runs in its own hibernating GenServer with monotonic scheduling and bounded task supervision.
          </p>
        </article>
        <article class="panel">
          <p class="micro-label">Verification</p>
          <p class="body-copy">
            Connection failures trigger a parallel reference check so local network blips never cause false downtime alerts.
          </p>
        </article>
        <article class="panel">
          <p class="micro-label">Safety</p>
          <p class="body-copy">
            Every target URL passes an IP-pinned SSRF fence at save time and check time, with durable Oban alert delivery.
          </p>
        </article>
      </div>
    </.page>
    """
  end
end
