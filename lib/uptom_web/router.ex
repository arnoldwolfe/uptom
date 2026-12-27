defmodule UptomWeb.Router do
  @moduledoc """
  HTTP and LiveView routing with explicit Content-Security-Policy headers and tenant auth boundaries.
  """

  use UptomWeb, :router

  import UptomWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {UptomWeb.Layouts, :root}
    plug :protect_from_forgery

    plug :put_secure_browser_headers, %{
      "content-security-policy" =>
        "default-src 'self'; img-src 'self' data:; connect-src 'self' ws: wss:; frame-ancestors 'none'"
    }

    plug :fetch_current_scope
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", UptomWeb do
    pipe_through :api

    get "/health", HealthController, :index
    get "/build.json", BuildController, :index
  end

  scope "/", UptomWeb do
    pipe_through :browser

    get "/", PageController, :index
    delete "/logout", SessionController, :delete
  end

  scope "/", UptomWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated]

    get "/login", SessionController, :new
    post "/login", SessionController, :create
    get "/register", RegistrationController, :new
    post "/register", RegistrationController, :create
  end

  scope "/", UptomWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :authenticated,
      on_mount: [{UptomWeb.UserAuth, :ensure_authenticated}] do
      live "/sites", SiteLive.Index, :index
      live "/sites/new", SiteLive.Index, :new
      live "/sites/:id", SiteLive.Show, :show
      live "/sites/:id/edit", SiteLive.Index, :edit
    end
  end
end
