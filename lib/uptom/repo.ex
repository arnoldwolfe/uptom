defmodule Uptom.Repo do
  use Ecto.Repo,
    otp_app: :uptom,
    adapter: Ecto.Adapters.Postgres
end
