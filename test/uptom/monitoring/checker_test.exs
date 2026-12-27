defmodule Uptom.Monitoring.CheckerTest do
  use Uptom.DataCase, async: true

  alias Uptom.Monitoring
  alias Uptom.Monitoring.{Checker, SiteInfo}

  test "atomically writes ping + site status and broadcasts slim delta on tenant-scoped topic" do
    scope = scope_fixture()
    site = site_fixture(scope)
    site_info = SiteInfo.from_site(site, scope.user.email)

    Phoenix.PubSub.subscribe(Uptom.PubSub, Checker.topic(scope.user_id, site.id))

    smart_pinger = fn _url, _opts -> {:up, %{status_code: 200, latency_ms: 27}} end

    assert {:up, %{status_code: 200, latency_ms: 27}} =
             Checker.check(site_info, smart_pinger: smart_pinger)

    assert_receive {:site_pinged, delta}
    assert delta.site_id == site.id
    assert delta.up == true
    assert delta.status_code == 200
    assert delta.latency_ms == 27
    assert %DateTime{} = delta.checked_at

    updated = Monitoring.get_site!(scope, site.id)
    assert updated.up == true
    assert %DateTime{} = updated.last_checked_at

    %{entries: [ping]} = Monitoring.list_site_pings(scope, site.id)
    assert ping.success == true
    assert ping.status_code == 200
    assert ping.latency_ms == 27
  end

  test "does not write ping or broadcast on :error network_issue outcome" do
    scope = scope_fixture()
    site = site_fixture(scope)
    site_info = SiteInfo.from_site(site, scope.user.email)

    Phoenix.PubSub.subscribe(Uptom.PubSub, Checker.topic(scope.user_id, site.id))

    smart_pinger = fn _url, _opts -> {:error, %{message: "network_issue", latency_ms: 4}} end

    assert {:error, %{message: "network_issue"}} =
             Checker.check(site_info, smart_pinger: smart_pinger)

    refute_receive {:site_pinged, _}
    assert %{entries: []} = Monitoring.list_site_pings(scope, site.id)
  end
end
