defmodule UptomWeb.Formatters do
  @moduledoc """
  Central display formatting for status labels, latencies, frequencies, and timestamps.
  """

  alias Uptom.Monitoring.Frequency

  def status_badge(true), do: {"Up", "badge-up"}
  def status_badge(false), do: {"Down", "badge-down"}
  def status_badge(nil), do: {"Pending", "badge-pending"}

  def format_latency(nil), do: "—"
  def format_latency(ms) when is_integer(ms), do: "#{ms} ms"

  def format_status_code(nil), do: "—"
  def format_status_code(code) when is_integer(code), do: Integer.to_string(code)

  def format_frequency(seconds) when is_integer(seconds) and seconds > 0 do
    Frequency.humanize_every(seconds)
  end

  def format_timestamp(nil), do: "Not checked yet"

  def format_timestamp(%DateTime{} = dt) do
    Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S UTC")
  end
end
