defmodule UptomWeb.ErrorJSON do
  @moduledoc """
  Stable JSON error envelope.
  """

  def render(template, _assigns) do
    %{errors: %{detail: Phoenix.Controller.status_message_from_template(template)}}
  end
end
