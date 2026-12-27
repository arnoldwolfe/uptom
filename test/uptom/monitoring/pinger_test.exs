defmodule Uptom.Monitoring.PingerTest do
  use ExUnit.Case, async: true

  alias Uptom.Monitoring.Pinger

  test "returns :up with status_code and latency_ms on 2xx response" do
    plug = fn conn -> Plug.Conn.send_resp(conn, 200, "ok") end

    assert {:up, %{status_code: 200, latency_ms: ms}} =
             Pinger.ping("https://example.com", req_options: [plug: plug])

    assert is_integer(ms) and ms >= 0
  end

  test "returns :down on 5xx and does not follow redirects" do
    server_err = fn conn -> Plug.Conn.send_resp(conn, 503, "down") end

    assert {:down, %{status_code: 503}} =
             Pinger.ping("https://example.com", req_options: [plug: server_err])

    redirect_plug = fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "http://169.254.169.254/latest/meta-data/")
      |> Plug.Conn.send_resp(302, "")
    end

    assert {:down, %{status_code: 302}} =
             Pinger.ping("https://example.com", req_options: [plug: redirect_plug])
  end

  test "returns :down with error message on transport exception" do
    error_plug = fn conn -> Req.Test.transport_error(conn, :econnrefused) end

    assert {:down, %{message: "econnrefused"}} =
             Pinger.ping("https://example.com", req_options: [plug: error_plug])
  end

  test "enforces UrlFence before opening a network connection" do
    assert {:error, %{message: "url_fence:blocked_ip"}} =
             Pinger.ping("http://169.254.169.254/latest/meta-data/")
  end

  test "halts oversized streaming bodies at max_response_bytes" do
    chunked_plug = fn conn ->
      conn = Plug.Conn.send_chunked(conn, 200)
      chunk = String.duplicate("a", 4_096)

      Enum.reduce_while(1..20, conn, fn _, acc ->
        case Plug.Conn.chunk(acc, chunk) do
          {:ok, next_conn} -> {:cont, next_conn}
          {:error, _} -> {:halt, acc}
        end
      end)
    end

    assert {:up, %{status_code: 200}} =
             Pinger.ping("https://example.com",
               max_response_bytes: 8_192,
               req_options: [plug: chunked_plug]
             )
  end
end
