defmodule Uptom.Monitoring.UrlFenceTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Uptom.Monitoring.UrlFence

  describe "validate_and_pin/2" do
    test "allows public IPv4 targets and returns pinned IP" do
      resolver = fn
        ~c"example.com", :inet -> {:ok, [{93, 184, 216, 34}]}
        ~c"example.com", :inet6 -> {:error, :nxdomain}
      end

      assert {:ok, %{host: "example.com", port: 443, pinned_ip: {93, 184, 216, 34}}} =
               UrlFence.validate_and_pin("https://example.com./health", resolver: resolver)
    end

    test "blocks loopback, RFC1918, CGNAT, link-local metadata, IPv4-mapped, and NAT64" do
      blocked_urls = [
        "http://127.0.0.1:4000/",
        "http://localhost/admin",
        "http://localhost./admin",
        "http://10.0.0.1/internal",
        "http://172.16.0.1/",
        "http://192.168.1.1/",
        "http://100.64.0.1/",
        "http://169.254.169.254/latest/meta-data/",
        "http://[::1]/",
        "http://[::ffff:127.0.0.1]/",
        "http://[64:ff9b::10.0.0.1]/",
        "http://[fe80::1]/",
        "http://[fc00::1]/",
        "http://user:pass@example.com/",
        "ftp://example.com/"
      ]

      for url <- blocked_urls do
        assert {:error, _reason} = UrlFence.validate_and_pin(url),
               "expected #{url} to be rejected"
      end
    end

    test "fails closed if any resolved DNS address is private" do
      resolver = fn
        ~c"dual.example", :inet -> {:ok, [{93, 184, 216, 34}, {10, 0, 0, 5}]}
        ~c"dual.example", :inet6 -> {:error, :nxdomain}
      end

      assert {:error, :blocked_ip} =
               UrlFence.validate_and_pin("https://dual.example", resolver: resolver)
    end
  end

  property "all RFC1918 10.0.0.0/8 addresses are rejected" do
    check all(
            b <- integer(0..255),
            c <- integer(0..255),
            d <- integer(0..255),
            max_runs: 100
          ) do
      refute UrlFence.public_ip?({10, b, c, d})
    end
  end

  property "all IPv4-mapped loopback addresses are rejected" do
    check all(
            b <- integer(0..255),
            c <- integer(0..255),
            d <- integer(0..255),
            max_runs: 100
          ) do
      g = 127 * 256 + b
      h = c * 256 + d
      refute UrlFence.public_ip?({0, 0, 0, 0, 0, 0xFFFF, g, h})
    end
  end

  property "validate_syntax/1 is total on arbitrary strings" do
    check all(input <- string(:printable, max_length: 80), max_runs: 100) do
      result = UrlFence.validate_syntax(input)
      assert match?({:ok, _}, result) or match?({:error, _}, result)
    end
  end
end
