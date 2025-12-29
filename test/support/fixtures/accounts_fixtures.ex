defmodule InsurLedger.AccountsFixtures do
  @moduledoc """
  Test fixtures for the Accounts context.

  Provides factory functions for creating test users with valid data.
  """

  alias InsurLedger.Accounts.User
  alias InsurLedger.Repo

  @doc """
  Creates a user with valid Ghana phone number and PIN.

  ## Options
    * `:phone` - Override the generated phone number
    * `:pin` - Override the PIN (default: "1234")
    * `:status` - Override the status (default: :active)
    * `:first_name` - Override first name
    * `:last_name` - Override last name

  ## Examples

      user = user_fixture()
      user = user_fixture(phone: "+233201234567", status: :suspended)
  """
  def user_fixture(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive]) |> rem(900_000_000) |> Kernel.+(100_000_000)

    pin = Map.get(attrs, :pin, "1234")

    default_attrs = %{
      phone: "+233#{unique_num}",
      pin: pin,
      pin_confirmation: pin,
      first_name: "Test",
      last_name: "User"
    }

    merged_attrs = Map.merge(default_attrs, Map.drop(attrs, [:pin]))

    {:ok, user} =
      %User{}
      |> User.registration_changeset(merged_attrs)
      |> Repo.insert()

    # Apply any status changes if requested
    status = Map.get(attrs, :status)

    if status && status != :pending_verification do
      user
      |> User.status_changeset(status)
      |> Repo.update!()
    else
      user
    end
  end

  @doc """
  Creates an active (verified) user.

  Same as `user_fixture/1` but defaults to :active status.
  """
  def active_user_fixture(attrs \\ %{}) do
    attrs
    |> Map.put(:status, :active)
    |> user_fixture()
  end

  @doc """
  Returns valid user registration attributes.

  Useful for testing changesets without creating records.
  """
  def valid_user_attributes(attrs \\ %{}) do
    unique_num = System.unique_integer([:positive]) |> rem(900_000_000) |> Kernel.+(100_000_000)

    Map.merge(
      %{
        phone: "+233#{unique_num}",
        pin: "1234",
        pin_confirmation: "1234",
        first_name: "Test",
        last_name: "User"
      },
      attrs
    )
  end
end
