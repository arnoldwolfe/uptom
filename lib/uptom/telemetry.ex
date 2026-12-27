defmodule Uptom.Telemetry do
  @moduledoc """
  Telemetry supervisor and bounded-cardinality metrics definitions.

  Tags are restricted to bounded enums (`:route`, `:outcome`, `:status_class`)
  and never include user IDs, site IDs, or raw request paths.
  """

  use Supervisor
  import Telemetry.Metrics

  def start_link(arg) do
    Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
  end

  @impl true
  def init(_arg) do
    children = [
      {:telemetry_poller, measurements: periodic_measurements(), period: 10_000}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  def metrics do
    [
      summary("uptom.pinger.done.duration_ms",
        tags: [:outcome, :status_class],
        unit: :millisecond
      ),
      counter("uptom.rate_limiter.overflow.count",
        tags: [:outcome]
      ),
      summary("uptom.boot_loader.hydrated.duration_ms",
        unit: :millisecond
      ),
      counter("uptom.ping_pruner.done.deleted_count",
        tags: [:outcome]
      ),
      summary("uptom.repo.query.total_time",
        unit: {:native, :millisecond}
      ),
      summary("vm.memory.total", unit: {:byte, :kilobyte}),
      summary("vm.total_run_queue_lengths.total")
    ]
  end

  defp periodic_measurements do
    []
  end
end
