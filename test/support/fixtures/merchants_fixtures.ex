defmodule InsurLedger.MerchantsFixtures do
  @moduledoc """
  Test fixtures for the Merchants context.

  Provides factory functions for creating merchants, locations, and terminals.
  """

  alias InsurLedger.Repo
  alias InsurLedger.Merchants.{Merchant, Location, Terminal}
  alias InsurLedger.Ledger.Account

  import InsurLedger.AccountsFixtures, only: [user_fixture: 0]

  @doc """
  Creates a merchant with a settlement account.

  ## Options
    * `:business_name` - Override business name
    * `:business_type` - Override type (default: :retail)
    * `:status` - Override status (default: :active)
    * `:owner_phone` - Override owner phone
    * `:owner_id` - Override owner (default: creates a new user)

  ## Examples

      merchant = merchant_fixture()
      merchant = merchant_fixture(business_name: "Test Shop", status: :suspended)
  """
  def merchant_fixture(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    # Create a user for the owner if not provided
    owner_id = Map.get(attrs, :owner_id) || user_fixture().id

    default_attrs = %{
      business_name: "Test Business #{unique_num}",
      business_type: :retail,
      owner_id: owner_id,
      owner_phone: "+233#{rem(unique_num, 900_000_000) + 100_000_000}",
      status: :active
    }

    merged_attrs = Map.merge(default_attrs, Map.new(attrs))

    # Create merchant without the settlement account workflow
    {:ok, merchant} =
      %Merchant{}
      |> Merchant.create_changeset(merged_attrs)
      |> Repo.insert()

    # Create a settlement account for the merchant
    # Note: Settlement accounts use :liability type (platform owes merchant)
    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        code: "TEST-SETTLE-#{merchant.merchant_code}",
        name: "Test Settlement - #{merchant.business_name}",
        account_type: :liability,
        currency: "GHS",
        balance: 0
      })
      |> Repo.insert()

    # Link settlement account
    {:ok, merchant} =
      merchant
      |> Ecto.Changeset.change(%{settlement_account_id: account.id})
      |> Repo.update()

    Repo.preload(merchant, :settlement_account)
  end

  @doc """
  Creates a location for a merchant.

  ## Options
    * `:merchant_id` - Required. The merchant UUID
    * `:name` - Override location name
    * `:address` - Override address
    * `:status` - Override status (default: :active)

  ## Examples

      location = location_fixture(merchant_id: merchant.id)
  """
  def location_fixture(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    default_attrs = %{
      name: "Test Location #{unique_num}",
      address: "123 Test Street, Accra",
      status: :active
    }

    merged_attrs = Map.merge(default_attrs, Map.new(attrs))

    {:ok, location} =
      %Location{}
      |> Location.changeset(merged_attrs)
      |> Repo.insert()

    location
  end

  @doc """
  Creates a terminal for a location.

  ## Options
    * `:location_id` - Required. The location UUID
    * `:name` - Override terminal name
    * `:terminal_type` - Override type (default: :qr)
    * `:status` - Override status (default: :active)

  ## Examples

      terminal = terminal_fixture(location)
  """
  def terminal_fixture(%Location{} = location, attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    default_attrs = %{
      name: "Terminal #{unique_num}",
      terminal_type: :qr
    }

    merged_attrs = Map.merge(default_attrs, Map.new(attrs))

    {:ok, terminal} =
      %Terminal{}
      |> Terminal.create_changeset(location, merged_attrs)
      |> Repo.insert()

    terminal
  end

  @doc """
  Creates a complete merchant hierarchy: merchant -> location -> terminal.

  Returns a map with all created entities.

  ## Examples

      %{merchant: m, location: l, terminal: t} = merchant_hierarchy_fixture()
  """
  def merchant_hierarchy_fixture(attrs \\ %{}) do
    merchant = merchant_fixture(Map.get(attrs, :merchant, %{}))

    location =
      Map.get(attrs, :location, %{})
      |> Map.put(:merchant_id, merchant.id)
      |> location_fixture()

    terminal = terminal_fixture(location, Map.get(attrs, :terminal, %{}))

    # Preload relationships
    terminal = Repo.preload(terminal, location: :merchant)

    %{
      merchant: merchant,
      location: location,
      terminal: terminal
    }
  end

  @doc """
  Returns valid merchant attributes for testing changesets.

  Note: Creates a user for owner_id if not provided.
  """
  def valid_merchant_attributes(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive])

    # Create a user for the owner if not provided
    owner_id = Map.get(attrs, :owner_id) || user_fixture().id

    Map.merge(
      %{
        business_name: "Valid Business #{unique_num}",
        business_type: :retail,
        owner_id: owner_id,
        owner_phone: "+233#{rem(unique_num, 900_000_000) + 100_000_000}"
      },
      attrs
    )
  end
end
