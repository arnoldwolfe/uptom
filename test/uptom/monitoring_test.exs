defmodule Uptom.MonitoringTest do
  use Uptom.DataCase, async: true
  use Oban.Testing, repo: Uptom.Repo

  import Swoosh.TestAssertions

  alias Uptom.Monitoring
  alias Uptom.Monitoring.{Site, SiteInfo}
  alias Uptom.Workers.{AlertWorker, PingPrunerWorker}

  test "enforces strict tenant scoping across users" do
    scope_a = scope_fixture()
    scope_b = scope_fixture()

    site_a = site_fixture(scope_a, %{name: "Tenant A Site"})

    assert Enum.map(Monitoring.list_sites(scope_a), & &1.id) == [site_a.id]
    assert Monitoring.list_sites(scope_b) == []
    assert Monitoring.get_site(scope_b, site_a.id) == nil
  end

  test "paginates site pings with composite keyset cursor and fetches latest via LATERAL" do
    scope = scope_fixture()
    site = site_fixture(scope)
    now = DateTime.utc_now()

    pings =
      for i <- 1..5 do
        site_ping_fixture(site, %{
          started_at: DateTime.add(now, -i * 60, :second),
          status_code: 200,
          latency_ms: i * 10
        })
      end

    assert Monitoring.latest_pings_for_sites(scope, []) == %{}
    latest_map = Monitoring.latest_pings_for_sites(scope, [site.id])
    assert latest_map[site.id].id == hd(pings).id

    page1 = Monitoring.list_site_pings(scope, site.id, limit: 2)
    assert length(page1.entries) == 2
    assert page1.next_cursor != nil

    page2 = Monitoring.list_site_pings(scope, site.id, limit: 2, cursor: page1.next_cursor)
    assert length(page2.entries) == 2

    page3 = Monitoring.list_site_pings(scope, site.id, limit: 2, cursor: page2.next_cursor)
    assert length(page3.entries) == 1
    assert page3.next_cursor == nil

    seen_ids = Enum.map(page1.entries ++ page2.entries ++ page3.entries, & &1.id)
    assert length(Enum.uniq(seen_ids)) == 5
  end

  test "detects overdue sites via partial index aggregate and prunes old pings" do
    scope = scope_fixture()
    stale_site = site_fixture(scope, %{frequency: 60})
    stale_time = DateTime.add(DateTime.utc_now(), -300, :second)

    Repo.update_all(from(s in Site, where: s.id == ^stale_site.id),
      set: [last_checked_at: stale_time]
    )

    assert Monitoring.count_overdue_sites() >= 1

    old_ping =
      site_ping_fixture(stale_site, %{
        started_at: DateTime.add(DateTime.utc_now(), -45 * 86_400, :second)
      })

    fresh_ping = site_ping_fixture(stale_site, %{started_at: DateTime.utc_now()})

    assert :ok = perform_job(PingPrunerWorker, %{"retention_days" => 30})
    assert %{entries: [remaining]} = Monitoring.list_site_pings(scope, stale_site.id)
    assert remaining.id == fresh_ping.id
    assert remaining.id != old_ping.id
  end

  test "enqueues and delivers status alerts through Oban AlertWorker" do
    scope = scope_fixture()
    site = site_fixture(scope)
    info = SiteInfo.from_site(site, scope.user.email)

    assert {:ok, %Oban.Job{}} = AlertWorker.enqueue(info, {:down, %{status_code: 503}})

    assert_enqueued(
      worker: AlertWorker,
      args: %{"site_id" => site.id, "status" => "down", "status_code" => 503}
    )

    assert :ok =
             perform_job(AlertWorker, %{
               "site_id" => site.id,
               "email" => scope.user.email,
               "name" => site.name,
               "url" => site.url,
               "status" => "down",
               "status_code" => 503
             })

    assert_email_sent(subject: "#{site.name} is DOWN")
  end
end
