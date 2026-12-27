defmodule UptomWeb.SessionHTML do
  @moduledoc """
  Sign-in form HTML template.
  """

  use UptomWeb, :html

  def new(assigns) do
    ~H"""
    <.page eyebrow="Account access" title="Sign in" subtitle="Enter your account email and password.">
      <div class="panel form-panel">
        <p :if={@error_message} class="flash flash-error" role="alert">{@error_message}</p>
        <form action={~p"/login"} method="post" class="stack-form">
          <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
          <label class="field-label">
            <span class="micro-label">Email</span>
            <input
              type="email"
              name="session[email]"
              required
              autocomplete="email"
              class="field-input"
            />
          </label>
          <label class="field-label">
            <span class="micro-label">Password</span>
            <input
              type="password"
              name="session[password]"
              required
              autocomplete="current-password"
              class="field-input"
            />
          </label>
          <div class="form-actions">
            <button type="submit" class="btn-primary">Sign in</button>
            <a href={~p"/register"} class="nav-link">Create an account</a>
          </div>
        </form>
      </div>
    </.page>
    """
  end
end
