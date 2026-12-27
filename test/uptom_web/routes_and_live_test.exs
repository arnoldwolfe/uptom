defmodule UptomWeb.RoutesAndLiveTest do
  use UptomWeb.ConnCase, async: true

  alias Uptom.Monitoring
  alias Uptom.Monitoring.Checker

  describe "route x role authorization matrix" do
    test "public health and build endpoints answer without authentication", %{conn: conn} do
      health_conn = get(conn, ~p"/health")
      assert json_response(health_conn, 200)["status"] == "ok"

      build_conn = get(conn, ~p"/build.json")
      body = json_response(build_conn, 200)
      assert body["app"] == "uptom"
      assert is_binary(body["version"])
    end

    test "anonymous users are redirected away from protected LiveViews", %{conn: conn} do
      assert redirected_to(get(conn, ~p"/sites")) == ~p"/login"
      assert redirected_to(get(conn, ~p"/sites/new")) == ~p"/login"
    end

    test "authenticated users cannot view another tenant's site", %{conn: conn} do
      %{conn: conn_a} = register_and_log_in_user(%{conn: conn})
      scope_b = scope_fixture()
      site_b = site_fixture(scope_b, %{name: "Secret B"})

      assert {:error, {:live_redirect, %{to: "/sites"}}} = live(conn_a, ~p"/sites/#{site_b.id}")
    end
  end

  describe "SiteLive real-time dashboard and SQL query-count budget" do
    setup :register_and_log_in_user

    test "mounts within SQL budget, creates/deletes sites, and receives tenant-scoped PubSub updates",
         %{
           conn: conn,
           scope: scope
         } do
      site = site_fixture(scope, %{name: "Status API", url: "https://status.example.com"})
      site_ping_fixture(site, %{status_code: 200, latency_ms: 33})

      # Gate /sites mount (dead HTTP render + connected WS mount) with a strict SQL query-count budget.
      ref = make_ref()
      counter = :counters.new(1, [])
      test_pid = self()

      :telemetry.attach(
        ref,
        [:uptom, :repo, :query],
        fn _ev, _m, _meta, c ->
          callers = Process.get(:"$callers") || []

          if self() == test_pid or test_pid in callers do
            :counters.add(c, 1, 1)
          end
        end,
        counter
      )

      {:ok, view, html} = live(conn, ~p"/sites")
      :telemetry.detach(ref)

      # Dead render: 1 token auth + 1 list_sites + 1 LATERAL latest_pings = 3 queries.
      # Connected mount: 1 token auth + 1 list_sites + 1 LATERAL latest_pings = 3 queries.
      # Total budget for full HTTP + WebSocket handshake: <= 6 SQL queries (zero N+1).
      assert :counters.get(counter, 1) <= 6
      assert html =~ "Status API"
      assert html =~ "33 ms"

      # Broadcast a live ping delta on the tenant-scoped topic.
      delta = %{
        site_id: site.id,
        up: false,
        status_code: 503,
        latency_ms: 148,
        checked_at: DateTime.utc_now()
      }

      Phoenix.PubSub.broadcast(
        Uptom.PubSub,
        Checker.topic(scope.user_id, site.id),
        {:site_pinged, delta}
      )

      rendered = render(view)
      assert rendered =~ "Down"
      assert rendered =~ "148 ms"

      # Delete action removes the row from both DB and rendered UI.
      view |> element(~s(button[phx-value-site-id="#{site.id}"])) |> render_click()
      refute render(view) =~ "Status API"
      assert Monitoring.get_site(scope, site.id) == nil
    end

    test "SiteLive.Show renders bounded ping stream and live updates", %{conn: conn, scope: scope} do
      site = site_fixture(scope, %{name: "Checkout", url: "https://checkout.example.com"})
      site_ping_fixture(site, %{status_code: 200, latency_ms: 19})

      {:ok, view, html} = live(conn, ~p"/sites/#{site.id}")
      assert html =~ "Checkout"
      assert html =~ "19 ms"

      delta = %{
        site_id: site.id,
        up: true,
        status_code: 200,
        latency_ms: 77,
        checked_at: DateTime.utc_now()
      }

      Phoenix.PubSub.broadcast(
        Uptom.PubSub,
        Checker.topic(scope.user_id, site.id),
        {:site_pinged, delta}
      )

      assert render(view) =~ "77 ms"
    end
  end
end
