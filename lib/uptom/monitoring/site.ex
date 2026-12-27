defmodule Uptom.Monitoring.Site do
  @moduledoc """
  Monitored website schema with optimistic locking and SSRF-fenced URL validation.
  """

  use Uptom.Schema

  import Ecto.Changeset

  alias Uptom.Accounts.User
  alias Uptom.Monitoring.{Frequency, SitePing, UrlFence}

  schema "sites" do
    field :name, :string
    field :url, :string
    field :frequency, :integer, default: 300
    field :enabled, :boolean, default: true
    field :up, :boolean
    field :last_checked_at, :utc_datetime_usec
    field :lock_version, :integer, default: 1

    belongs_to :user, User
    has_many :site_pings, SitePing, on_delete: :delete_all

    timestamps()
  end

  @doc """
  Builds a changeset for creating or updating a site.
  Accepts `:fence_opts` to inject DNS resolvers in tests.
  """
  def changeset(site, attrs, opts \\ []) do
    fence_opts = Keyword.get(opts, :fence_opts, [])
    check_dns? = Keyword.get(opts, :check_dns, false)

    site
    |> cast(attrs, [:name, :url, :frequency, :enabled])
    |> validate_required([:name, :url, :frequency])
    |> update_change(:name, &String.trim/1)
    |> update_change(:url, &String.trim/1)
    |> validate_length(:name, min: 1, max: 120)
    |> validate_length(:url, min: 8, max: 2048)
    |> validate_inclusion(:frequency, Frequency.allowed_values())
    |> validate_url(check_dns?, fence_opts)
    |> clear_status_if_disabled()
    |> optimistic_lock(:lock_version)
  end

  defp validate_url(changeset, check_dns?, fence_opts) do
    validate_change(changeset, :url, fn :url, url ->
      result =
        if check_dns? do
          UrlFence.validate_and_pin(url, fence_opts)
        else
          UrlFence.validate_syntax(url)
        end

      case result do
        {:ok, _} -> []
        {:error, reason} -> [url: fence_error_message(reason)]
      end
    end)
  end

  defp fence_error_message(:invalid_url), do: "must be a valid http or https URL"
  defp fence_error_message(:userinfo_not_allowed), do: "must not include embedded credentials"
  defp fence_error_message(:blocked_host), do: "host is not permitted for monitoring"
  defp fence_error_message(:blocked_ip), do: "resolves to a private or reserved network address"
  defp fence_error_message(:invalid_port), do: "port must be between 1 and 65535"
  defp fence_error_message(:dns_resolution_failed), do: "host could not be resolved"

  defp clear_status_if_disabled(changeset) do
    if get_change(changeset, :enabled) == false do
      put_change(changeset, :up, nil)
    else
      changeset
    end
  end
end
