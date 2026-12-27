defmodule UptomWeb.HealthController do
  @moduledoc """
  End-to-end monitoring watchdog endpoint.

  Returns HTTP 200 when zero enabled sites are overdue, or HTTP 503 with the overdue count.
  """

  use UptomWeb, :controller

  alias Uptom.Monitoring

  def index(conn, _params) do
    overdue = Monitoring.count_overdue_sites()

    if overdue == 0 do
      json(conn, %{status: "ok", overdue_sites: 0})
    else
      conn
      |> put_status(:service_unavailable)
      |> json(%{status: "degraded", overdue_sites: overdue})
    end
  end
end
