defmodule Uptom.Email do
  @moduledoc """
  HTML and plain-text email builders for site status transition alerts.
  """

  import Swoosh.Email

  alias Phoenix.HTML

  def alert(params) when is_map(params) do
    email_address = Map.fetch!(params, "email")
    name = Map.fetch!(params, "name")
    url = Map.fetch!(params, "url")
    status = Map.fetch!(params, "status")
    status_text = if status == "up", do: "UP", else: "DOWN"
    details_text = describe_details(params)
    brand = Application.get_env(:uptom, :brand_name, "Uptom")
    from_email = Application.get_env(:uptom, :from_email, "alerts@uptom.local")

    new()
    |> to(email_address)
    |> from({brand, from_email})
    |> subject("#{name} is #{status_text}")
    |> text_body(render_text(name, url, status_text, details_text, brand))
    |> html_body(render_html(name, url, status_text, details_text, brand))
  end

  defp describe_details(%{"status_code" => code}) when is_integer(code) do
    "Server returned HTTP status #{code}."
  end

  defp describe_details(%{"message" => "timeout"}), do: "Request timed out."
  defp describe_details(%{"message" => "econnrefused"}), do: "Connection refused."
  defp describe_details(%{"message" => "nxdomain"}), do: "DNS lookup failed."

  defp describe_details(%{"message" => msg}) when is_binary(msg) and msg != "",
    do: "Check failed: #{msg}."

  defp describe_details(_), do: nil

  defp render_text(name, url, status_text, nil, brand) do
    """
    #{name} is #{status_text}
    #{url}

    Sent by #{brand}.
    """
  end

  defp render_text(name, url, status_text, details_text, brand) do
    """
    #{name} is #{status_text}
    #{url}

    #{details_text}

    Sent by #{brand}.
    """
  end

  defp render_html(name, url, status_text, details_text, brand) do
    safe_name = escape(name)
    safe_url = escape(url)
    safe_brand = escape(brand)

    detail_block =
      if details_text do
        "<p><strong>#{escape(details_text)}</strong></p>"
      else
        ""
      end

    """
    <div>
      <p><a href="#{safe_url}">#{safe_name}</a> is <strong>#{status_text}</strong>.</p>
      #{detail_block}
      <p><small>Sent by #{safe_brand}.</small></p>
    </div>
    """
  end

  defp escape(value) do
    value |> HTML.html_escape() |> HTML.safe_to_string()
  end
end
