defmodule InsurLedger.Insurance.Insurer do
  @moduledoc """
  Represents an insurance company in the InsurLedger platform.

  An insurer is a company that underwrites insurance policies. Each insurer:
  - Has a unique code for identification (e.g., "SIC", "ENTERPRISE")
  - Operates in a specific country (GH or NG)
  - Has API integration for policy submission
  - Defines commission structure per product type
  - Supports specific insurance product types

  Insurer lifecycle:
  - active: Accepting new policies
  - inactive: Not accepting new policies
  - maintenance: Temporarily unavailable for system maintenance
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @insurer_statuses [:active, :inactive, :maintenance]
  @supported_countries ["GH", "NG"]
  @api_types ["SOAP", "REST", "GraphQL"]
  @product_types ["motor", "health", "life", "property", "travel", "marine", "fire"]

  schema "insurers" do
    # Identification
    field :name, :string
    field :code, :string
    field :short_name, :string

    # Country/market
    field :country, :string, default: "GH"

    # Status
    field :status, Ecto.Enum, values: @insurer_statuses, default: :active

    # API integration configuration
    field :api_endpoint, :string
    field :api_type, :string, default: "SOAP"
    field :api_version, :string
    field :api_credentials, :map, default: %{}

    # Supported products (e.g., ["motor", "health", "life"])
    field :supported_products, {:array, :string}, default: []

    # Commission structure per product type
    # e.g., %{"motor" => %{"agent" => 15, "broker" => 5}}
    field :commission_structure, :map, default: %{}

    # Contact information
    field :contact_name, :string
    field :contact_email, :string
    field :contact_phone, :string

    # Business information
    field :license_number, :string
    field :address, :string

    # Integration settings
    field :webhook_url, :string
    field :sandbox_mode, :boolean, default: false
    field :auto_submit_policies, :boolean, default: false

    # Relationships
    has_many :policies, InsurLedger.Insurance.Policy

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for creating a new insurer.
  """
  def create_changeset(insurer, attrs) do
    insurer
    |> cast(attrs, [
      :name,
      :code,
      :short_name,
      :country,
      :api_endpoint,
      :api_type,
      :api_version,
      :api_credentials,
      :supported_products,
      :commission_structure,
      :contact_name,
      :contact_email,
      :contact_phone,
      :license_number,
      :address,
      :webhook_url,
      :sandbox_mode,
      :auto_submit_policies
    ])
    |> validate_required([:name, :code, :country, :supported_products, :commission_structure])
    |> validate_inclusion(:country, @supported_countries)
    |> validate_inclusion(:api_type, @api_types)
    |> validate_supported_products()
    |> validate_commission_structure()
    |> upcase_code()
    |> unique_constraint(:code)
    |> unique_constraint([:name, :country])
  end

  @doc """
  Changeset for updating insurer settings.
  """
  def update_changeset(insurer, attrs) do
    insurer
    |> cast(attrs, [
      :name,
      :short_name,
      :api_endpoint,
      :api_type,
      :api_version,
      :supported_products,
      :commission_structure,
      :contact_name,
      :contact_email,
      :contact_phone,
      :license_number,
      :address,
      :webhook_url,
      :sandbox_mode,
      :auto_submit_policies
    ])
    |> validate_required([:name])
    |> validate_inclusion(:api_type, @api_types)
    |> validate_supported_products()
    |> validate_commission_structure()
    |> unique_constraint([:name, :country])
  end

  @doc """
  Changeset for updating API credentials securely.
  """
  def api_credentials_changeset(insurer, credentials) do
    insurer
    |> change(api_credentials: credentials)
  end

  @doc """
  Changeset for updating insurer status.
  """
  def status_changeset(insurer, status) when status in @insurer_statuses do
    change(insurer, status: status)
  end

  @doc """
  Changeset for activating an insurer (sets status to active).
  """
  def activate_changeset(insurer) do
    change(insurer, status: :active)
  end

  @doc """
  Returns true if insurer is accepting new policies.
  """
  def accepting_policies?(%__MODULE__{status: :active}), do: true
  def accepting_policies?(_), do: false

  @doc """
  Returns true if insurer supports the given product type.
  """
  def supports_product?(%__MODULE__{supported_products: products}, product_type) do
    product_type in products
  end

  @doc """
  Gets the commission rates for a specific product type.

  ## Returns
  - {:ok, %{agent: rate, broker: rate}} if product is supported
  - {:error, :product_not_supported} if product is not in commission structure
  """
  def get_commission_rates(%__MODULE__{commission_structure: structure}, product_type) do
    case Map.get(structure, product_type) do
      nil ->
        {:error, :product_not_supported}

      rates when is_map(rates) ->
        {:ok, %{
          agent: Map.get(rates, "agent", 0),
          broker: Map.get(rates, "broker", 0)
        }}
    end
  end

  @doc """
  Returns true if sandbox mode is enabled.
  """
  def sandbox?(%__MODULE__{sandbox_mode: true}), do: true
  def sandbox?(_), do: false

  @doc """
  Returns the list of valid product types.
  """
  def valid_product_types, do: @product_types

  # Private helpers

  defp validate_supported_products(changeset) do
    products = get_field(changeset, :supported_products) || []

    invalid_products = Enum.filter(products, fn p -> p not in @product_types end)

    if Enum.empty?(invalid_products) do
      changeset
    else
      add_error(
        changeset,
        :supported_products,
        "contains invalid product types: #{Enum.join(invalid_products, ", ")}"
      )
    end
  end

  defp validate_commission_structure(changeset) do
    structure = get_field(changeset, :commission_structure) || %{}
    products = get_field(changeset, :supported_products) || []

    # Check that all supported products have commission rates defined
    missing_products =
      products
      |> Enum.filter(fn p -> not Map.has_key?(structure, p) end)

    # Check that commission rates are valid (0-100)
    invalid_rates =
      structure
      |> Enum.flat_map(fn {product, rates} ->
        rates
        |> Enum.filter(fn {_key, rate} ->
          not is_number(rate) or rate < 0 or rate > 100
        end)
        |> Enum.map(fn {key, _rate} -> "#{product}.#{key}" end)
      end)

    changeset =
      if Enum.empty?(missing_products) do
        changeset
      else
        add_error(
          changeset,
          :commission_structure,
          "missing rates for products: #{Enum.join(missing_products, ", ")}"
        )
      end

    if Enum.empty?(invalid_rates) do
      changeset
    else
      add_error(
        changeset,
        :commission_structure,
        "has invalid rates: #{Enum.join(invalid_rates, ", ")}"
      )
    end
  end

  defp upcase_code(changeset) do
    case get_change(changeset, :code) do
      nil -> changeset
      code -> put_change(changeset, :code, String.upcase(code))
    end
  end
end
