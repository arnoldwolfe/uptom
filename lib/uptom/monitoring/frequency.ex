defmodule Uptom.Monitoring.Frequency do
  @moduledoc """
  Allowed polling intervals and human-readable formatting helpers.
  """

  @allowed_minutes [1, 2, 3, 5, 10, 15, 20, 30, 45, 60]
  @allowed_seconds Enum.map(@allowed_minutes, &(&1 * 60))

  def allowed_values, do: @allowed_seconds

  def humanize_every(seconds) when is_integer(seconds) and seconds > 0 do
    "every #{humanize(seconds, omit_ones: true)}"
  end

  def humanize(seconds, opts \\ []) when is_integer(seconds) and seconds > 0 do
    omit_ones = Keyword.get(opts, :omit_ones, false)

    cond do
      rem(seconds, 3600) == 0 -> format_unit(div(seconds, 3600), "hour", omit_ones)
      rem(seconds, 60) == 0 -> format_unit(div(seconds, 60), "minute", omit_ones)
      true -> format_unit(seconds, "second", omit_ones)
    end
  end

  defp format_unit(1, unit, true), do: unit
  defp format_unit(1, unit, false), do: "1 #{unit}"
  defp format_unit(n, unit, _omit_ones), do: "#{n} #{unit}s"
end
