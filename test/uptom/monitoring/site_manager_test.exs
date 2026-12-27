defmodule Uptom.Monitoring.SiteManagerTest do
  use ExUnit.Case, async: true

  alias Uptom.Monitoring.{CheckSupervisor, SiteInfo, SiteManager}

  setup ctx do
    registry = ctx.test
    start_supervised!({Registry, keys: :unique, name: registry})
    task_sup = start_supervised!(Task.Supervisor)
    check_sup = start_supervised!({CheckSupervisor, name: nil})

    {:ok, registry: registry, task_sup: task_sup, check_sup: check_sup}
  end

  defp build_site_info(overrides) do
    base = %SiteInfo{
      id: Uniq.UUID.uuid7(),
      user_id: Uniq.UUID.uuid7(),
      name: "Docs",
      url: "https://example.com",
      frequency: 300,
      email: "owner@example.com",
      last_checked_at: DateTime.utc_now(),
      up: true
    }

    struct!(base, overrides)
  end

  test "pure transition/2 alerts only on :up -> :down and :down -> :up" do
    assert {:up, false} = SiteManager.transition(nil, {:up, %{status_code: 200}})
    assert {:down, false} = SiteManager.transition(nil, {:down, %{status_code: 503}})
    assert {:down, true} = SiteManager.transition(:up, {:down, %{status_code: 503}})
    assert {:down, false} = SiteManager.transition(:down, {:down, %{status_code: 503}})
    assert {:up, true} = SiteManager.transition(:down, {:up, %{status_code: 200}})
    assert {:up, false} = SiteManager.transition(:up, {:up, %{status_code: 200}})
    assert {:up, false} = SiteManager.transition(:up, {:error, %{message: "network_issue"}})
  end

  test "hydrates persisted :down status so recovery after restart still sends alert", ctx do
    parent = self()
    site = build_site_info(%{up: false, last_checked_at: nil})

    check_fun = fn _site, _opts -> {:up, %{status_code: 200, latency_ms: 10}} end
    alert_fun = fn s, res -> send(parent, {:alerted, s.id, res}) end

    assert :ok =
             CheckSupervisor.add_or_update_site(site,
               supervisor: ctx.check_sup,
               registry: ctx.registry,
               task_supervisor: ctx.task_sup,
               check_fun: check_fun,
               alert_fun: alert_fun
             )

    assert_receive {:alerted, site_id, {:up, %{status_code: 200}}}, 1_000
    assert site_id == site.id
  end

  test "slow alert delivery never blocks the SiteManager mailbox", ctx do
    parent = self()
    site = build_site_info(%{up: true, last_checked_at: nil})

    check_fun = fn _site, _opts -> {:down, %{status_code: 503, latency_ms: 15}} end

    alert_fun = fn _s, _res ->
      send(parent, :alert_started)

      receive do
        :release_alert -> :ok
      end
    end

    assert :ok =
             CheckSupervisor.add_or_update_site(site,
               supervisor: ctx.check_sup,
               registry: ctx.registry,
               task_supervisor: ctx.task_sup,
               check_fun: check_fun,
               alert_fun: alert_fun
             )

    assert_receive :alert_started, 1_000

    [{pid, _}] = Registry.lookup(ctx.registry, site.id)
    # SiteManager must answer synchronously immediately even while alert task is blocked.
    state = :sys.get_state(pid)
    assert state.status == :down

    # format_status must redact the email address.
    redacted = SiteManager.format_status(%{state: state})
    assert redacted.state.site.email == "[REDACTED]"

    assert :ok =
             CheckSupervisor.remove_site(site.id,
               supervisor: ctx.check_sup,
               registry: ctx.registry
             )

    assert CheckSupervisor.count_active(ctx.check_sup) == 0
  end
end
