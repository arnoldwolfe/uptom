defmodule Uptom.Monitoring.SiteInfo do
  @moduledoc """
  Compact immutable projection held in `SiteManager` state.

  Avoids keeping live Ecto schemas or associations inside long-running GenServers.
  """

  @enforce_keys [:id, :user_id, :name, :url, :frequency, :email, :last_checked_at, :up]
  defstruct [:id, :user_id, :name, :url, :frequency, :email, :last_checked_at, :up]

  @type t :: %__MODULE__{
          id: String.t(),
          user_id: String.t(),
          name: String.t(),
          url: String.t(),
          frequency: pos_integer(),
          email: String.t(),
          last_checked_at: DateTime.t() | nil,
          up: boolean() | nil
        }

  def from_site(site, email) when is_binary(email) do
    %__MODULE__{
      id: site.id,
      user_id: site.user_id,
      name: site.name,
      url: site.url,
      frequency: site.frequency,
      email: email,
      last_checked_at: site.last_checked_at,
      up: site.up
    }
  end
end
