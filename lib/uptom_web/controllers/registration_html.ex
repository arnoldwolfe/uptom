defmodule UptomWeb.RegistrationHTML do
  @moduledoc """
  Account registration form HTML template.
  """

  use UptomWeb, :html

  def new(assigns) do
    assigns = assign(assigns, :form, to_form(assigns.changeset, as: :user))

    ~H"""
    <.page
      eyebrow="New account"
      title="Register"
      subtitle="Passwords require at least 12 characters and are hashed with Argon2id."
    >
      <div class="panel form-panel">
        <form action={~p"/register"} method="post" class="stack-form">
          <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
          <label class="field-label">
            <span class="micro-label">Name</span>
            <input
              type="text"
              name="user[name]"
              value={@form[:name].value}
              required
              autocomplete="name"
              class="field-input"
            />
            <.field_errors errors={@form[:name].errors} />
          </label>
          <label class="field-label">
            <span class="micro-label">Email</span>
            <input
              type="email"
              name="user[email]"
              value={@form[:email].value}
              required
              autocomplete="email"
              class="field-input"
            />
            <.field_errors errors={@form[:email].errors} />
          </label>
          <label class="field-label">
            <span class="micro-label">Password</span>
            <input
              type="password"
              name="user[password]"
              required
              minlength="12"
              autocomplete="new-password"
              class="field-input"
            />
            <.field_errors errors={@form[:password].errors} />
          </label>
          <div class="form-actions">
            <button type="submit" class="btn-primary">Register</button>
            <a href={~p"/login"} class="nav-link">Sign in instead</a>
          </div>
        </form>
      </div>
    </.page>
    """
  end
end
