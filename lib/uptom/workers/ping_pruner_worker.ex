defmodule Uptom.Workers.PingPrunerWorker do
  @moduledoc """
  Scheduled Oban worker pruning `site_pings` rows older than the configured retention window.
  """

  use Oban.Worker,
    queue: :maintenance,
    max_attempts: 3

  alias Uptom.Monitoring

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    retention_days =
      Map.get(args, "retention_days", Application.get_env(:uptom, :ping_retention_days, 30))

    cutoff = DateTime.add(DateTime.utc_now(), -retention_days * 86_400, :second)
    deleted = Monitoring.prune_pings_before(cutoff)

    :telemetry.execute(
      [:uptom, :ping_pruner, :done],
      %{deleted_count: deleted},
      %{outcome: :ok}
    )

    :ok
  end
end
