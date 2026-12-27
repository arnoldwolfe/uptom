defmodule Uptom.Monitoring.Pinger do
  @moduledoc """
  Bounded, SSRF-fenced HTTP uptime prober built on Req.

  Locks `retry: false`, `redirect: false`, `http_errors: :return`, and `decode_body: false`,
  allowlists transport options, enforces an overall monotonic deadline, caps streamed
  response bytes, and pins outbound targets through `Uptom.Monitoring.UrlFence`.
  """

  alias Uptom.Monitoring.UrlFence

  @allowed_req_options [:finch, :connect_options, :receive_timeout, :pool_timeout, :plug]
  @default_timeout_ms 5_000
  @default_max_bytes 65_536

  @type ping_outcome ::
          {:up, %{status_code: pos_integer(), latency_ms: non_neg_integer()}}
          | {:down,
             %{
               optional(:status_code) => pos_integer(),
               optional(:message) => String.t(),
               latency_ms: non_neg_integer()
             }}
          | {:error, %{message: String.t(), latency_ms: non_neg_integer()}}

  @doc """
  Executes a single bounded HTTP GET probe against `url`.
  """
  def ping(url, opts \\ []) when is_binary(url) do
    started_mono = System.monotonic_time(:millisecond)

    total_ms =
      Keyword.get(
        opts,
        :timeout_ms,
        Application.get_env(:uptom, :ping_timeout_ms, @default_timeout_ms)
      )

    max_bytes =
      Keyword.get(
        opts,
        :max_response_bytes,
        Application.get_env(:uptom, :ping_max_response_bytes, @default_max_bytes)
      )

    deadline_mono = started_mono + total_ms
    req_opts = opts |> Keyword.get(:req_options, []) |> Keyword.take(@allowed_req_options)

    result =
      if Keyword.has_key?(req_opts, :plug) do
        execute_request(url, [], req_opts, started_mono, deadline_mono, max_bytes)
      else
        ping_fenced(url, opts, req_opts, started_mono, deadline_mono, max_bytes)
      end

    emit_telemetry(result, started_mono)
    result
  end

  defp ping_fenced(url, opts, req_opts, started_mono, deadline_mono, max_bytes) do
    fence_opts = Keyword.get(opts, :fence_opts, [])

    case UrlFence.validate_and_pin(url, fence_opts) do
      {:ok, %{uri: uri, host: host, port: port, pinned_ip: pinned_ip}} ->
        {pinned_url, headers, pinned_req_opts} =
          build_pinned_request(uri, host, port, pinned_ip, req_opts)

        execute_request(
          pinned_url,
          headers,
          pinned_req_opts,
          started_mono,
          deadline_mono,
          max_bytes
        )

      {:error, reason} ->
        {:error, %{message: "url_fence:#{reason}", latency_ms: elapsed_ms(started_mono)}}
    end
  end

  defp build_pinned_request(uri, host, port, pinned_ip, req_opts) do
    ip_host = format_ip_for_uri(pinned_ip)
    pinned_uri = %{uri | host: ip_host, port: port}
    host_header = format_host_header(uri.scheme, host, port)
    headers = [{"host", host_header}]

    # Req forbids combining `connect_options:` with a named `:finch` pool.
    pinned_req_opts =
      if Keyword.has_key?(req_opts, :finch) do
        req_opts
      else
        transport_opts =
          if uri.scheme == "https" do
            [hostname: host]
          else
            []
          end

        existing_connect = Keyword.get(req_opts, :connect_options, [])
        Keyword.put(req_opts, :connect_options, Keyword.merge(existing_connect, transport_opts))
      end

    {URI.to_string(pinned_uri), headers, pinned_req_opts}
  end

  defp execute_request(target_url, headers, req_opts, started_mono, deadline_mono, max_bytes) do
    remaining_ms = max(deadline_mono - System.monotonic_time(:millisecond), 1)
    receive_timeout = min(Keyword.get(req_opts, :receive_timeout, remaining_ms), remaining_ms)

    request_opts =
      req_opts
      |> Keyword.delete(:pool_timeout)
      |> Keyword.merge(
        method: :get,
        url: target_url,
        headers: headers,
        retry: false,
        redirect: false,
        http_errors: :return,
        decode_body: false,
        receive_timeout: receive_timeout,
        into: bounded_stream_collector(deadline_mono, max_bytes)
      )

    case Req.request(request_opts) do
      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        {:up, %{status_code: status, latency_ms: elapsed_ms(started_mono)}}

      {:ok, %Req.Response{status: status}} ->
        {:down, %{status_code: status, latency_ms: elapsed_ms(started_mono)}}

      {:error, exception} ->
        {:down, %{message: format_error(exception), latency_ms: elapsed_ms(started_mono)}}
    end
  end

  defp bounded_stream_collector(deadline_mono, max_bytes) do
    fn {:data, chunk}, {req, resp} ->
      seen = (resp.private[:uptom_bytes] || 0) + byte_size(chunk)
      resp = Req.Response.put_private(resp, :uptom_bytes, seen)

      cond do
        System.monotonic_time(:millisecond) > deadline_mono ->
          {:halt, {req, resp}}

        seen >= max_bytes ->
          {:halt, {req, resp}}

        true ->
          {:cont, {req, resp}}
      end
    end
  end

  defp format_ip_for_uri(ip) when tuple_size(ip) == 4 do
    ip |> :inet.ntoa() |> List.to_string()
  end

  defp format_ip_for_uri(ip) when tuple_size(ip) == 8 do
    "[#{ip |> :inet.ntoa() |> List.to_string()}]"
  end

  defp format_host_header("http", host, 80), do: host
  defp format_host_header("https", host, 443), do: host
  defp format_host_header(_scheme, host, port), do: "#{host}:#{port}"

  defp format_error(%{reason: reason}) when is_atom(reason), do: Atom.to_string(reason)
  defp format_error(%{reason: reason}), do: inspect(reason)
  defp format_error(exception) when is_exception(exception), do: Exception.message(exception)
  defp format_error(other), do: inspect(other)

  defp elapsed_ms(started_mono) do
    max(System.monotonic_time(:millisecond) - started_mono, 0)
  end

  defp emit_telemetry({outcome, details}, started_mono) do
    status_class = status_class(Map.get(details, :status_code))

    :telemetry.execute(
      [:uptom, :pinger, :done],
      %{duration_ms: elapsed_ms(started_mono)},
      %{outcome: outcome, status_class: status_class}
    )
  end

  defp status_class(code) when is_integer(code) and code in 200..299, do: :"2xx"
  defp status_class(code) when is_integer(code) and code in 300..399, do: :"3xx"
  defp status_class(code) when is_integer(code) and code in 400..499, do: :"4xx"
  defp status_class(code) when is_integer(code) and code in 500..599, do: :"5xx"
  defp status_class(_), do: :none
end
