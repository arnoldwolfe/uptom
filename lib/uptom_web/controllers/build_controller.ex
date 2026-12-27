defmodule UptomWeb.BuildController do
  @moduledoc """
  Serves build provenance metadata at `/build.json` for post-deploy verification.
  """

  use UptomWeb, :controller

  def index(conn, _params) do
    json(conn, %{
      app: "uptom",
      version: Application.spec(:uptom, :vsn) |> to_string(),
      commit: Application.get_env(:uptom, :build_commit, "dev"),
      built_at: Application.get_env(:uptom, :built_at, "dev")
    })
  end
end
