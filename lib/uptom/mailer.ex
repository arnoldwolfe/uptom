defmodule Uptom.Mailer do
  @moduledoc """
  Swoosh mailer for status-change alert delivery.
  """

  use Swoosh.Mailer, otp_app: :uptom
end
