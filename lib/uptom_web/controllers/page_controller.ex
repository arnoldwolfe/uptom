defmodule UptomWeb.PageController do
  @moduledoc """
  Landing page controller redirecting signed-in users straight to `/sites`.
  """

  use UptomWeb, :controller

  def index(conn, _params) do
    if conn.assigns[:current_scope] do
      redirect(conn, to: ~p"/sites")
    else
      render(conn, :index)
    end
  end
end
