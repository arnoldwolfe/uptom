defmodule Uptom.Monitoring.SmartPingerTest do
  use ExUnit.Case, async: true

  alias Uptom.Monitoring.SmartPinger

  setup do
    sup = start_supervised!(Task.Supervisor)
    {:ok, sup: sup}
  end

  test "returns immediately on 2xx or HTTP error status without invoking netcheck", %{sup: sup} do
    parent = self()

    pinger = fn url, _opts ->
      send(parent, {:called, url})
      {:down, %{status_code: 500, latency_ms: 12}}
    end

    assert {:down, %{status_code: 500}} =
             SmartPinger.ping("https://target.example",
               pinger: pinger,
               netcheck_url: "https://netcheck.example",
               task_supervisor: sup
             )

    assert_receive {:called, "https://target.example"}
    refute_receive {:called, "https://netcheck.example"}
  end

  test "classifies as network_issue when both retry and netcheck hit connection errors", %{
    sup: sup
  } do
    pinger = fn _url, _opts -> {:down, %{message: "econnrefused", latency_ms: 5}} end

    assert {:error, %{message: "network_issue"}} =
             SmartPinger.ping("https://target.example",
               pinger: pinger,
               netcheck_url: "https://netcheck.example",
               task_supervisor: sup
             )
  end

  test "returns target :down when target fails retry while netcheck succeeds", %{sup: sup} do
    pinger = fn
      "https://target.example", _opts -> {:down, %{message: "econnrefused", latency_ms: 5}}
      "https://netcheck.example", _opts -> {:up, %{status_code: 200, latency_ms: 3}}
    end

    assert {:down, %{message: "econnrefused"}} =
             SmartPinger.ping("https://target.example",
               pinger: pinger,
               netcheck_url: "https://netcheck.example",
               task_supervisor: sup
             )
  end

  test "shuts down netcheck task cleanly when target recovers on retry", %{sup: sup} do
    counter = :counters.new(1, [])

    pinger = fn
      "https://target.example", _opts ->
        n = :counters.get(counter, 1)
        :counters.add(counter, 1, 1)

        if n == 0 do
          {:down, %{message: "timeout", latency_ms: 5}}
        else
          {:up, %{status_code: 200, latency_ms: 4}}
        end

      "https://netcheck.example", _opts ->
        receive do
          :never -> :ok
        end
    end

    assert {:up, %{status_code: 200}} =
             SmartPinger.ping("https://target.example",
               pinger: pinger,
               netcheck_url: "https://netcheck.example",
               task_supervisor: sup,
               timeout_ms: 1_000
             )

    # All tasks under the isolated supervisor must be shut down immediately.
    assert Task.Supervisor.children(sup) == []
  end
end
