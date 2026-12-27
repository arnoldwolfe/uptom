defmodule Uptom.Monitoring.UrlFence do
  @moduledoc """
  SSRF guard and IP-pinning validator for outbound monitored URLs.

  Resolves both IPv4 (`:inet`) and IPv6 (`:inet6`), strips trailing DNS root dots,
  denies if any resolved address falls inside private, loopback, CGNAT, link-local,
  metadata, unspecified, multicast, IPv4-mapped IPv6, or NAT64 ranges, and returns
  a pinned IP for safe outbound connections.
  """

  import Bitwise

  @blocked_hosts MapSet.new(["localhost", "localhost.localdomain", "metadata.google.internal"])

  @doc """
  Validates URL syntax and scheme without performing DNS resolution.
  Used as the fast first gate during changeset validation.
  """
  def validate_syntax(url) when is_binary(url) do
    trimmed = String.trim(url)

    case URI.parse(trimmed) do
      %URI{scheme: scheme, host: host, port: port} = uri
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        clean_host = normalize_host(host)
        check_host_syntax(uri, clean_host, port)

      _ ->
        {:error, :invalid_url}
    end
  end

  def validate_syntax(_), do: {:error, :invalid_url}

  @doc """
  Validates a URL and resolves its DNS targets, returning a pinned safe IP.

  Accepts `:resolver` (a function `(host_charlist, family) -> {:ok, [ip]} | {:error, reason}`)
  and `:allow_private` (defaults to false; only enabled in explicitly opt-in local tests).
  """
  def validate_and_pin(url, opts \\ []) when is_binary(url) do
    allow_private =
      Keyword.get(
        opts,
        :allow_private,
        Application.get_env(:uptom, :url_fence_allow_private, false)
      )

    resolver = Keyword.get(opts, :resolver, &default_resolve/2)

    with {:ok, %{uri: uri, host: host, port: port}} <- validate_syntax(url),
         {:ok, ips} <- resolve_all(host, resolver),
         :ok <- verify_ips(ips, allow_private) do
      pinned_ip = pick_pinned_ip(ips)
      {:ok, %{uri: uri, host: host, port: port, pinned_ip: pinned_ip, ips: ips}}
    end
  end

  @doc """
  Returns true when an IPv4 or IPv6 tuple is a publicly routable address.
  """
  def public_ip?({a, b, c, d}) when a in 0..255 and b in 0..255 and c in 0..255 and d in 0..255 do
    not blocked_ipv4?({a, b, c, d})
  end

  def public_ip?({a, b, c, d, e, f, g, h})
      when a in 0..65_535 and b in 0..65_535 and c in 0..65_535 and d in 0..65_535 and
             e in 0..65_535 and f in 0..65_535 and g in 0..65_535 and h in 0..65_535 do
    not blocked_ipv6?({a, b, c, d, e, f, g, h})
  end

  def public_ip?(_), do: false

  defp check_host_syntax(uri, clean_host, port) do
    cond do
      clean_host == "" ->
        {:error, :invalid_url}

      uri.userinfo != nil ->
        {:error, :userinfo_not_allowed}

      MapSet.member?(@blocked_hosts, clean_host) ->
        {:error, :blocked_host}

      not valid_port?(port) ->
        {:error, :invalid_port}

      true ->
        {:ok, %{uri: uri, host: clean_host, port: port}}
    end
  end

  defp normalize_host(host) do
    host
    |> String.trim()
    |> String.trim_trailing(".")
    |> String.downcase()
  end

  defp valid_port?(port) when is_integer(port) and port in 1..65_535, do: true
  defp valid_port?(_), do: false

  defp resolve_all(host, resolver) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, ip} ->
        {:ok, [ip]}

      {:error, _} ->
        charlist = String.to_charlist(host)
        v4 = extract_ips(resolver.(charlist, :inet))
        v6 = extract_ips(resolver.(charlist, :inet6))
        ips = Enum.uniq(v4 ++ v6)

        if ips == [] do
          {:error, :dns_resolution_failed}
        else
          {:ok, ips}
        end
    end
  end

  defp extract_ips({:ok, ips}) when is_list(ips), do: ips
  defp extract_ips(_), do: []

  defp default_resolve(host_charlist, family) do
    :inet.getaddrs(host_charlist, family)
  end

  defp verify_ips(_ips, true), do: :ok

  defp verify_ips(ips, false) do
    if Enum.all?(ips, &public_ip?/1) do
      :ok
    else
      {:error, :blocked_ip}
    end
  end

  defp pick_pinned_ip(ips) do
    Enum.find(ips, fn ip -> tuple_size(ip) == 4 end) || hd(ips)
  end

  defp blocked_ipv4?({0, _, _, _}), do: true
  defp blocked_ipv4?({10, _, _, _}), do: true
  defp blocked_ipv4?({100, b, _, _}) when b in 64..127, do: true
  defp blocked_ipv4?({127, _, _, _}), do: true
  defp blocked_ipv4?({169, 254, _, _}), do: true
  defp blocked_ipv4?({172, b, _, _}) when b in 16..31, do: true
  defp blocked_ipv4?({192, 0, 0, _}), do: true
  defp blocked_ipv4?({192, 0, 2, _}), do: true
  defp blocked_ipv4?({192, 168, _, _}), do: true
  defp blocked_ipv4?({198, b, _, _}) when b in 18..19, do: true
  defp blocked_ipv4?({198, 51, 100, _}), do: true
  defp blocked_ipv4?({203, 0, 113, _}), do: true
  defp blocked_ipv4?({a, _, _, _}) when a >= 224, do: true
  defp blocked_ipv4?(_), do: false

  defp blocked_ipv6?({0, 0, 0, 0, 0, 0, 0, 0}), do: true
  defp blocked_ipv6?({0, 0, 0, 0, 0, 0, 0, 1}), do: true

  # IPv4-mapped IPv6 (::ffff:0:0/96) and IPv4-translated / SIIT
  defp blocked_ipv6?({0, 0, 0, 0, 0, 0xFFFF, g, h}) do
    blocked_ipv4?(embedded_ipv4(g, h))
  end

  # Well-known NAT64 prefix (64:ff9b::/96) and local-use NAT64 (64:ff9b:1::/48)
  defp blocked_ipv6?({0x0064, 0xFF9B, 0, 0, 0, 0, g, h}) do
    blocked_ipv4?(embedded_ipv4(g, h))
  end

  defp blocked_ipv6?({0x0064, 0xFF9B, 1, _, _, _, _, _}), do: true

  # Unique local fc00::/7, link-local fe80::/10, multicast ff00::/8, documentation 2001:db8::/32
  defp blocked_ipv6?({a, _, _, _, _, _, _, _}) when (a &&& 0xFE00) == 0xFC00, do: true
  defp blocked_ipv6?({a, _, _, _, _, _, _, _}) when (a &&& 0xFFC0) == 0xFE80, do: true
  defp blocked_ipv6?({a, _, _, _, _, _, _, _}) when (a &&& 0xFF00) == 0xFF00, do: true
  defp blocked_ipv6?({0x2001, 0x0DB8, _, _, _, _, _, _}), do: true
  defp blocked_ipv6?(_), do: false

  defp embedded_ipv4(g, h) do
    {g >>> 8, g &&& 0xFF, h >>> 8, h &&& 0xFF}
  end
end
