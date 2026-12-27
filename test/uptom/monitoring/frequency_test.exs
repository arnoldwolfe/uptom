defmodule Uptom.Monitoring.FrequencyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Uptom.Monitoring.Frequency

  test "formats standard allowed intervals cleanly" do
    assert Frequency.humanize_every(60) == "every minute"
    assert Frequency.humanize_every(300) == "every 5 minutes"
    assert Frequency.humanize_every(3600) == "every hour"
    assert Frequency.humanize(45) == "45 seconds"
  end

  property "humanize_every/1 always produces a non-empty string with a unit" do
    check all(seconds <- integer(1..86_400), max_runs: 100) do
      text = Frequency.humanize_every(seconds)
      assert String.starts_with?(text, "every ")
      assert text =~ ~r/(second|minute|hour)/
    end
  end
end
