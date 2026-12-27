defmodule UptomWeb.Layouts do
  @moduledoc """
  Root HTML document and application chrome shell.
  """

  use UptomWeb, :html

  def root(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="csrf-token" content={get_csrf_token()} />
        <title>{assigns[:page_title] || "Uptom — Website Uptime Monitoring"}</title>
        <link rel="icon" type="image/svg+xml" href={~p"/images/favicon.svg"} />
        <link rel="icon" type="image/png" sizes="32x32" href={~p"/images/favicon-32x32.png"} />
        <link rel="icon" type="image/png" sizes="16x16" href={~p"/images/favicon-16x16.png"} />
        <link rel="icon" href={~p"/favicon.ico"} />
        <link rel="apple-touch-icon" sizes="180x180" href={~p"/images/apple-touch-icon.png"} />
        <link rel="stylesheet" href={~p"/css/app.css"} />
      </head>
      <body>
        <header class="chrome-band">
          <div class="chrome-inner">
            <a href={~p"/"} class="brand-mark">
              <span class="brand-dot" aria-hidden="true"></span>
              <span>Uptom</span>
            </a>
            <nav class="chrome-nav" aria-label="Primary">
              <%= if assigns[:current_scope] do %>
                <.link navigate={~p"/sites"} class="nav-link">Sites</.link>
                <span class="nav-meta">{@current_scope.user.email}</span>
                <form action={~p"/logout"} method="post" class="inline-form">
                  <input type="hidden" name="_method" value="delete" />
                  <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
                  <button type="submit" class="btn-ghost">Sign out</button>
                </form>
              <% else %>
                <a href={~p"/login"} class="nav-link">Sign in</a>
                <a href={~p"/register"} class="btn-primary">Register</a>
              <% end %>
            </nav>
          </div>
        </header>
        <main class="app-main">
          <.flash_group flash={@flash} />
          {@inner_content}
        </main>
      </body>
    </html>
    """
  end

  def app(assigns) do
    ~H"""
    {@inner_content}
    """
  end
end
