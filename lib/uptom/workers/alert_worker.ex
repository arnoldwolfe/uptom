defmodule Uptom.Workers.AlertWorker do
  @moduledoc """
  Durable Oban worker delivering site status transition alert emails with retries.
  """

  use Oban.Worker,
    queue: :alerts,
    max_attempts: 5,
    unique: [period: 60, keys: [:site_id, :status]]

  alias Uptom.{Email, Mailer}
  alias Uptom.Monitoring.SiteInfo

  def enqueue(%SiteInfo{} = site, {outcome, details}) when outcome in [:up, :down] do
    args = %{
      "site_id" => site.id,
      "email" => site.email,
      "name" => site.name,
      "url" => site.url,
      "status" => Atom.to_string(outcome),
      "status_code" => Map.get(details, :status_code),
      "message" => Map.get(details, :message)
    }

    args
    |> new()
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    args
    |> Email.alert()
    |> Mailer.deliver()
    |> case do
      {:ok, _metadata} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
