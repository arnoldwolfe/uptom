defmodule Uptom.RateLimiterTest do
  use ExUnit.Case, async: true

  alias Uptom.RateLimiter

  setup ctx do
    table = ctx.test
    start_supervised!({RateLimiter, name: table, table: table, sweep_interval_ms: 60_000})
    {:ok, table: table}
  end

  test "enforces monotonic GCRA burst limit and recovers as clock advances", %{table: table} do
    opts = [table: table, now_ms: 1_000]

    assert :ok = RateLimiter.check({:ip, "1.2.3.4"}, 3, 3_000, opts)
    assert :ok = RateLimiter.check({:ip, "1.2.3.4"}, 3, 3_000, opts)
    assert :ok = RateLimiter.check({:ip, "1.2.3.4"}, 3, 3_000, opts)
    assert :ok = RateLimiter.check({:ip, "1.2.3.4"}, 3, 3_000, opts)

    assert {:error, :rate_limited, retry_ms} =
             RateLimiter.check({:ip, "1.2.3.4"}, 3, 3_000, opts)

    assert retry_ms > 0

    # Advancing monotonic clock past retry_ms restores capacity.
    assert :ok =
             RateLimiter.check({:ip, "1.2.3.4"}, 3, 3_000, table: table, now_ms: 1_000 + retry_ms)
  end

  test "checks IP bucket before charging account bucket in check_login/3", %{table: table} do
    opts = [
      table: table,
      now_ms: 10_000,
      ip_limit: 1,
      ip_window_ms: 1_000,
      account_limit: 1,
      account_window_ms: 1_000
    ]

    assert :ok = RateLimiter.check_login("203.0.113.1", "a@example.com", opts)
    assert :ok = RateLimiter.check_login("203.0.113.1", "b@example.com", opts)

    assert {:error, :rate_limited, _} =
             RateLimiter.check_login("203.0.113.1", "victim@example.com", opts)

    # Victim's account bucket was never charged by the blocked IP.
    assert :ok = RateLimiter.check_login("203.0.113.2", "victim@example.com", opts)
  end

  test "fails open at max_entries and sweeps expired buckets with select_delete", %{table: table} do
    ref = make_ref()
    parent = self()

    :telemetry.attach(
      ref,
      [:uptom, :rate_limiter, :overflow],
      fn _event, measurements, metadata, _ ->
        send(parent, {:overflow, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(ref) end)

    for i <- 1..3 do
      assert :ok = RateLimiter.check({:k, i}, 2, 1_000, table: table, max_entries: 3, now_ms: 500)
    end

    assert :ok = RateLimiter.check({:k, 4}, 2, 1_000, table: table, max_entries: 3, now_ms: 500)
    assert_receive {:overflow, %{count: 1}, %{outcome: :fail_open}}

    # Sweep entries whose TAT is below 5_000
    assert RateLimiter.sweep(table, 5_000) == 3
  end
end
