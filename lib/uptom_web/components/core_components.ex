defmodule UptomWeb.CoreComponents do
  @moduledoc """
  Shared UI primitives and the canonical `page/1` scaffold.
  """

  use Phoenix.Component

  alias Phoenix.HTML.Form

  attr :eyebrow, :string, default: nil
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :footnote, :string, default: nil
  slot :actions
  slot :aside
  slot :inner_block, required: true

  def page(assigns) do
    ~H"""
    <section class="page-shell">
      <header class="page-header">
        <div class="page-header-copy">
          <p :if={@eyebrow} class="micro-label">{@eyebrow}</p>
          <h1 class="page-title">{@title}</h1>
          <p :if={@subtitle} class="page-subtitle">{@subtitle}</p>
        </div>
        <div :if={@actions != []} class="page-actions">
          {render_slot(@actions)}
        </div>
      </header>
      <div class="page-body">
        <div class="page-main">
          {render_slot(@inner_block)}
        </div>
        <aside :if={@aside != []} class="page-aside">
          {render_slot(@aside)}
        </aside>
      </div>
      <footer :if={@footnote} class="page-footnote">
        {@footnote}
      </footer>
    </section>
    """
  end

  attr :flash, :map, required: true

  def flash_group(assigns) do
    ~H"""
    <div class="flash-stack" aria-live="polite">
      <p :if={msg = Phoenix.Flash.get(@flash, :info)} class="flash flash-info" role="status">
        {msg}
      </p>
      <p :if={msg = Phoenix.Flash.get(@flash, :error)} class="flash flash-error" role="alert">
        {msg}
      </p>
    </div>
    """
  end

  attr :errors, :list, default: []

  def field_errors(assigns) do
    ~H"""
    <div :if={@errors != []} class="field-errors">
      <p :for={msg <- @errors} class="field-error">{translate_error(msg)}</p>
    </div>
    """
  end

  def translate_error({msg, opts}) do
    Enum.reduce(opts, msg, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", fn _ -> to_string(value) end)
    end)
  end

  def translate_error(msg) when is_binary(msg), do: msg

  def input_value(form, field), do: Form.input_value(form, field)
end
