defmodule InsurLedger.P2P.P2PProfile do
  @moduledoc """
  Schema for P2P user profiles.

  Uses a separate `public_id` for QR codes to protect privacy -
  scanning a QR doesn't reveal the internal user_id.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @type t :: %__MODULE__{
          id: binary() | nil,
          user_id: binary() | nil,
          public_id: binary() | nil,
          handle: String.t() | nil,
          display_name: String.t(),
          qr_version: integer(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  schema "p2p_profiles" do
    field :user_id, :binary_id
    field :public_id, :binary_id
    field :handle, :string
    field :display_name, :string, default: "User"
    field :qr_version, :integer, default: 1

    timestamps(type: :utc_datetime_usec)
  end

  @required_fields ~w(user_id public_id)a
  @optional_fields ~w(handle display_name qr_version)a

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_format(:handle, ~r/^[a-z0-9_]{3,20}$/, message: "must be 3-20 lowercase alphanumeric or underscore")
    |> unique_constraint(:user_id)
    |> unique_constraint(:public_id)
    |> unique_constraint(:handle)
  end

  @doc """
  Creates a new profile changeset with auto-generated public_id.
  """
  def create_changeset(profile, attrs) do
    attrs = Map.put_new_lazy(attrs, :public_id, fn -> Ecto.UUID.generate() end)
    changeset(profile, attrs)
  end

  @doc """
  Updates a profile's display name or handle.
  """
  def update_changeset(profile, attrs) do
    profile
    |> cast(attrs, [:handle, :display_name])
    |> validate_format(:handle, ~r/^[a-z0-9_]{3,20}$/, message: "must be 3-20 lowercase alphanumeric or underscore")
    |> unique_constraint(:handle)
  end

  @doc """
  Regenerates the QR version, invalidating all previous dynamic QRs.
  """
  def regenerate_qr_changeset(profile) do
    profile
    |> change(qr_version: profile.qr_version + 1)
  end
end
