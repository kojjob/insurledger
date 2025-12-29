defmodule InsurLedgerWeb.Api.P2P.ProfileJSON do
  @moduledoc """
  JSON rendering for P2P profiles.
  """

  alias InsurLedger.P2P.P2PProfile

  @doc """
  Renders a single profile with all details (for owner).
  """
  def show(%{profile: profile}) do
    %{data: profile_data(profile)}
  end

  @doc """
  Renders a public profile (limited fields for lookup).
  """
  def public(%{profile: profile}) do
    %{data: public_profile_data(profile)}
  end

  defp profile_data(%P2PProfile{} = profile) do
    %{
      id: profile.id,
      public_id: profile.public_id,
      handle: profile.handle,
      display_name: profile.display_name,
      qr_version: profile.qr_version,
      inserted_at: profile.inserted_at,
      updated_at: profile.updated_at
    }
  end

  defp public_profile_data(%P2PProfile{} = profile) do
    %{
      public_id: profile.public_id,
      handle: profile.handle,
      display_name: profile.display_name
    }
  end
end
