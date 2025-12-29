defmodule InsurLedger.Insurance.Insurers do
  @moduledoc """
  The Insurers context manages insurance company entities.

  Insurers are companies that:
  - Underwrite insurance policies
  - Define commission structures per product type
  - Provide API integration for policy submission
  - Operate in specific markets (GH or NG)

  Insurer lifecycle:
  - active: Accepting new policies
  - inactive: Not accepting new policies
  - maintenance: Temporarily unavailable for system maintenance
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Insurance.Insurer

  require Logger

  # ============================================================================
  # Insurer CRUD Operations
  # ============================================================================

  @doc """
  Creates a new insurer.

  ## Parameters
  - attrs: Map containing:
    - :name (required) - Full company name
    - :code (required) - Unique identifier code (e.g., "SIC", "ENTERPRISE")
    - :country (required) - Operating country ("GH" or "NG")
    - :supported_products (required) - List of product types
    - :commission_structure (required) - Map of product -> rates
    - :api_endpoint (optional) - API endpoint URL
    - :api_type (optional) - "SOAP", "REST", or "GraphQL"
    - :api_version (optional)
    - :contact_name, :contact_email, :contact_phone (optional)

  ## Returns
  - {:ok, insurer} on success
  - {:error, changeset} on validation failure
  """
  def create_insurer(attrs) do
    %Insurer{}
    |> Insurer.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Gets an insurer by ID.

  Returns nil if not found.
  """
  def get_insurer(id) do
    Repo.get(Insurer, id)
  end

  @doc """
  Gets an insurer by ID.

  Raises Ecto.NoResultsError if not found.
  """
  def get_insurer!(id) do
    Repo.get!(Insurer, id)
  end

  @doc """
  Gets an insurer by code.

  ## Returns
  - {:ok, insurer} if found
  - {:error, :not_found} if not found
  """
  def get_insurer_by_code(code) do
    code = String.upcase(code)

    case Repo.get_by(Insurer, code: code) do
      nil -> {:error, :not_found}
      insurer -> {:ok, insurer}
    end
  end

  @doc """
  Lists all insurers with optional filters.

  ## Options
  - :limit - Maximum number of insurers to return (default: 100)
  - :offset - Number of records to skip (default: 0)
  - :status - Filter by status (:active, :inactive, :maintenance)
  - :country - Filter by country ("GH" or "NG")
  - :product_type - Filter by supported product type
  """
  def list_insurers(opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)
    country = Keyword.get(opts, :country)
    product_type = Keyword.get(opts, :product_type)

    query =
      from i in Insurer,
        order_by: [asc: i.name],
        limit: ^limit,
        offset: ^offset

    query =
      if status do
        where(query, [i], i.status == ^status)
      else
        query
      end

    query =
      if country do
        where(query, [i], i.country == ^country)
      else
        query
      end

    query =
      if product_type do
        where(query, [i], ^product_type in i.supported_products)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Lists all active insurers that support a specific product type.

  ## Parameters
  - product_type: The insurance product type (e.g., "motor", "health")
  - country: Optional country filter ("GH" or "NG")

  ## Returns
  - List of matching insurers
  """
  def list_insurers_by_product(product_type, country \\ nil) do
    query =
      from i in Insurer,
        where: i.status == :active,
        where: ^product_type in i.supported_products,
        order_by: [asc: i.name]

    query =
      if country do
        where(query, [i], i.country == ^country)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Counts total insurers matching the given filters.

  ## Options
  - :status - Filter by status
  - :country - Filter by country
  - :product_type - Filter by supported product type
  """
  def count_insurers(opts \\ []) do
    status = Keyword.get(opts, :status)
    country = Keyword.get(opts, :country)
    product_type = Keyword.get(opts, :product_type)

    query = from(i in Insurer)

    query =
      if status do
        where(query, [i], i.status == ^status)
      else
        query
      end

    query =
      if country do
        where(query, [i], i.country == ^country)
      else
        query
      end

    query =
      if product_type do
        where(query, [i], ^product_type in i.supported_products)
      else
        query
      end

    Repo.aggregate(query, :count)
  end

  # ============================================================================
  # Insurer Status Management
  # ============================================================================

  @doc """
  Activates an insurer, allowing it to accept new policies.

  ## Returns
  - {:ok, insurer} on success
  - {:error, changeset} on failure
  """
  def activate_insurer(%Insurer{} = insurer) do
    insurer
    |> Insurer.status_changeset(:active)
    |> Repo.update()
  end

  @doc """
  Deactivates an insurer, preventing new policies.

  ## Returns
  - {:ok, insurer} on success
  - {:error, changeset} on failure
  """
  def deactivate_insurer(%Insurer{} = insurer) do
    insurer
    |> Insurer.status_changeset(:inactive)
    |> Repo.update()
  end

  @doc """
  Sets an insurer to maintenance mode.

  Used when the insurer's API is temporarily unavailable.

  ## Returns
  - {:ok, insurer} on success
  - {:error, changeset} on failure
  """
  def set_maintenance_mode(%Insurer{} = insurer) do
    insurer
    |> Insurer.status_changeset(:maintenance)
    |> Repo.update()
  end

  # ============================================================================
  # Insurer Settings
  # ============================================================================

  @doc """
  Updates insurer settings.

  ## Parameters
  - insurer: The insurer to update
  - attrs: Map containing updatable fields

  ## Returns
  - {:ok, insurer} on success
  - {:error, changeset} on validation failure
  """
  def update_insurer(%Insurer{} = insurer, attrs) do
    insurer
    |> Insurer.update_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Updates insurer API credentials.

  The credentials are stored encrypted and should include
  authentication details for the insurer's API.

  ## Parameters
  - insurer: The insurer to update
  - credentials: Map containing API credentials

  ## Returns
  - {:ok, insurer} on success
  - {:error, changeset} on failure
  """
  def update_api_credentials(%Insurer{} = insurer, credentials) when is_map(credentials) do
    insurer
    |> Insurer.api_credentials_changeset(credentials)
    |> Repo.update()
  end

  # ============================================================================
  # Commission Operations
  # ============================================================================

  @doc """
  Gets commission rates for a specific product type from an insurer.

  ## Parameters
  - insurer: The insurer to query
  - product_type: The product type (e.g., "motor", "health")

  ## Returns
  - {:ok, %{agent: rate, broker: rate}} if product is supported
  - {:error, :product_not_supported} if product is not in commission structure
  """
  def get_commission_rates(%Insurer{} = insurer, product_type) do
    Insurer.get_commission_rates(insurer, product_type)
  end

  @doc """
  Checks if an insurer supports a specific product type.

  ## Returns
  - true if product is supported
  - false otherwise
  """
  def supports_product?(%Insurer{} = insurer, product_type) do
    Insurer.supports_product?(insurer, product_type)
  end

  @doc """
  Gets all supported product types for an insurer.

  ## Returns
  - List of product type strings
  """
  def get_supported_products(%Insurer{supported_products: products}) do
    products
  end

  # ============================================================================
  # API Integration
  # ============================================================================

  @doc """
  Checks if an insurer is ready for API integration.

  An insurer is API-ready if:
  - Status is :active
  - Has an API endpoint configured
  - Has API credentials configured

  ## Returns
  - {:ok, :api_ready} if ready
  - {:error, reason} if not ready
  """
  def api_ready?(%Insurer{} = insurer) do
    cond do
      insurer.status != :active ->
        {:error, :insurer_not_active}

      is_nil(insurer.api_endpoint) or insurer.api_endpoint == "" ->
        {:error, :no_api_endpoint}

      is_nil(insurer.api_credentials) or insurer.api_credentials == %{} ->
        {:error, :no_api_credentials}

      true ->
        {:ok, :api_ready}
    end
  end

  @doc """
  Checks if an insurer is in sandbox mode.

  ## Returns
  - true if sandbox mode is enabled
  - false otherwise
  """
  def sandbox_mode?(%Insurer{} = insurer) do
    Insurer.sandbox?(insurer)
  end

  # ============================================================================
  # Query Helpers
  # ============================================================================

  @doc """
  Gets an insurer with preloaded associations.

  ## Options
  - :preload - List of associations to preload (default: [])

  ## Examples

      get_insurer_with_preloads(insurer_id, preload: [:policies])
  """
  def get_insurer_with_preloads(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    Insurer
    |> Repo.get(id)
    |> case do
      nil -> nil
      insurer -> Repo.preload(insurer, preloads)
    end
  end

  @doc """
  Searches insurers by name.

  ## Parameters
  - search_term: The term to search for in name

  ## Returns
  - List of matching insurers
  """
  def search_insurers(search_term) do
    search_pattern = "%#{search_term}%"

    from(i in Insurer,
      where: ilike(i.name, ^search_pattern) or ilike(i.code, ^search_pattern),
      order_by: [asc: i.name],
      limit: 50
    )
    |> Repo.all()
  end

  @doc """
  Returns the list of valid product types.
  """
  def valid_product_types do
    Insurer.valid_product_types()
  end
end
