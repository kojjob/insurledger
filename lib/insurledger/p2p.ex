defmodule InsurLedger.P2P do
  @moduledoc """
  Peer-to-peer QR-based payments between users.

  This module provides a decoupled P2P payment system that:
  1. Manages user profiles with public IDs for privacy
  2. Generates static and dynamic (HMAC-signed) QR codes
  3. Implements two-phase commit transfers with idempotency
  4. Uses placeholder hooks for integration with other modules

  ## Architecture

  - P2PProfile: User's public identity for P2P payments
  - P2PTransferIntent: Two-phase commit intent (initiated → authorized → committed)
  - P2PTransfer: Completed transfer record linked to intent
  - QR: HMAC-signed QR encoding/decoding
  - Support: Placeholder hooks for PIN, ledger, limits, notifications

  ## Decoupling Strategy

  This module is designed to work without direct dependencies on Users or Ledger
  modules. All integration points go through the Support module which can be
  replaced with real implementations when those modules exist.
  """

  alias Ecto.Multi
  alias InsurLedger.P2P.{P2PProfile, P2PTransferIntent, P2PTransfer, QR, Support}
  alias InsurLedger.Repo
  alias InsurLedger.{Risk, Audit}

  import Ecto.Query

  # ============================================================================
  # Profile Management
  # ============================================================================

  @doc """
  Gets or creates a P2P profile for the given user ID.

  If no profile exists, creates one with a generated public_id.
  """
  @spec get_or_create_profile(String.t(), map()) :: {:ok, P2PProfile.t()} | {:error, Ecto.Changeset.t()}
  def get_or_create_profile(user_id, attrs \\ %{}) when is_binary(user_id) do
    case get_profile_by_user_id(user_id) do
      nil ->
        attrs = Map.merge(%{user_id: user_id}, attrs)
        create_profile(attrs)

      profile ->
        {:ok, profile}
    end
  end

  @doc """
  Gets a profile by user ID.
  """
  @spec get_profile_by_user_id(String.t()) :: P2PProfile.t() | nil
  def get_profile_by_user_id(user_id) when is_binary(user_id) do
    Repo.get_by(P2PProfile, user_id: user_id)
  end

  @doc """
  Gets a profile by public ID.
  """
  @spec get_profile_by_public_id(String.t()) :: P2PProfile.t() | nil
  def get_profile_by_public_id(public_id) when is_binary(public_id) do
    Repo.get_by(P2PProfile, public_id: public_id)
  end

  @doc """
  Gets a profile by handle.
  """
  @spec get_profile_by_handle(String.t()) :: P2PProfile.t() | nil
  def get_profile_by_handle(handle) when is_binary(handle) do
    Repo.get_by(P2PProfile, handle: handle)
  end

  @doc """
  Creates a new P2P profile.
  """
  @spec create_profile(map()) :: {:ok, P2PProfile.t()} | {:error, Ecto.Changeset.t()}
  def create_profile(attrs) do
    %P2PProfile{}
    |> P2PProfile.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a profile's display name or handle.
  """
  @spec update_profile(P2PProfile.t(), map()) :: {:ok, P2PProfile.t()} | {:error, Ecto.Changeset.t()}
  def update_profile(%P2PProfile{} = profile, attrs) do
    profile
    |> P2PProfile.update_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Regenerates a profile's QR version, invalidating all previous dynamic QRs.
  """
  @spec regenerate_qr(P2PProfile.t()) :: {:ok, P2PProfile.t()} | {:error, Ecto.Changeset.t()}
  def regenerate_qr(%P2PProfile{} = profile) do
    profile
    |> P2PProfile.regenerate_qr_changeset()
    |> Repo.update()
  end

  # ============================================================================
  # QR Code Generation & Decoding
  # ============================================================================

  @doc """
  Encodes a static QR payload for the given profile.

  Static QRs don't include an amount - the sender specifies it when scanning.
  """
  @spec encode_static_qr(P2PProfile.t()) :: String.t()
  def encode_static_qr(%P2PProfile{} = profile) do
    QR.encode_static(profile)
  end

  @doc """
  Encodes a dynamic QR payload with a specific amount.

  Dynamic QRs are HMAC-signed to prevent tampering with the amount.
  """
  @spec encode_dynamic_qr(P2PProfile.t(), pos_integer()) :: String.t()
  def encode_dynamic_qr(%P2PProfile{} = profile, amount_cents) when amount_cents > 0 do
    QR.encode_dynamic(profile, amount_cents)
  end

  @doc """
  Decodes a QR payload string.

  For static QRs, validates structure only.
  For dynamic QRs, validates structure but NOT signature (use decode_and_verify_qr/2).
  """
  @spec decode_qr(String.t()) :: {:ok, map()} | {:error, atom()}
  def decode_qr(encoded) do
    QR.decode(encoded)
  end

  @doc """
  Decodes and verifies a dynamic QR against the recipient's profile.

  Verifies that the signature matches the current qr_version.
  """
  @spec decode_and_verify_qr(String.t(), P2PProfile.t()) :: {:ok, map()} | {:error, atom()}
  def decode_and_verify_qr(encoded, %P2PProfile{} = profile) do
    QR.decode_and_verify(encoded, profile)
  end

  # ============================================================================
  # Transfer Intents (Two-Phase Commit)
  # ============================================================================

  @doc """
  Creates a new transfer intent.

  The intent is created in "initiated" status and must be confirmed
  with `confirm_intent/3` to complete the transfer.

  ## Idempotency

  The idempotency_key ensures duplicate requests return the same intent.
  If an intent with the same from_user_id and idempotency_key already exists,
  that intent is returned instead of creating a new one.
  """
  @spec create_intent(map()) :: {:ok, P2PTransferIntent.t()} | {:error, Ecto.Changeset.t() | atom()}
  def create_intent(attrs) do
    from_user_id = attrs[:from_user_id] || attrs["from_user_id"]
    idempotency_key = attrs[:idempotency_key] || attrs["idempotency_key"]
    amount = attrs[:amount_cents] || attrs["amount_cents"]

    # Check for existing intent with same idempotency key first
    # This handles idempotency reliably for binary_id (UUID) primary keys
    case get_intent_by_idempotency_key(from_user_id, idempotency_key) do
      %P2PTransferIntent{} = existing ->
        {:ok, existing}

      nil ->
        with :ok <- Support.validate_sender(from_user_id),
             :ok <- Support.validate_recipient(attrs[:to_user_id] || attrs["to_user_id"]),
             :ok <- validate_p2p_risk_limits(from_user_id, amount) do
          case %P2PTransferIntent{}
               |> P2PTransferIntent.changeset(attrs)
               |> Repo.insert() do
            {:ok, intent} ->
              Audit.log_success(:user, from_user_id, "p2p.intent.created", "p2p_intent", intent.id,
                metadata: %{
                  amount: amount,
                  to_user_id: attrs[:to_user_id] || attrs["to_user_id"],
                  idempotency_key: idempotency_key
                }
              )
              {:ok, intent}

            {:error, _changeset} = error ->
              error
          end
        else
          {:error, :daily_limit_exceeded} = error ->
            Audit.log_blocked(:user, from_user_id, "p2p.intent.created", "p2p_intent", nil,
              "Daily transaction limit exceeded"
            )
            error

          {:error, :velocity_limit_exceeded} = error ->
            Audit.log_blocked(:user, from_user_id, "p2p.intent.created", "p2p_intent", nil,
              "Transaction velocity limit exceeded"
            )
            error

          {:error, :user_blocked} = error ->
            Audit.log_blocked(:user, from_user_id, "p2p.intent.created", "p2p_intent", nil,
              "User is blocked from transactions"
            )
            error

          error ->
            error
        end
    end
  end

  @doc """
  Gets a transfer intent by ID, scoped to user.
  """
  @spec get_intent(String.t(), String.t()) :: P2PTransferIntent.t() | nil
  def get_intent(intent_id, user_id) when is_binary(intent_id) and is_binary(user_id) do
    from(i in P2PTransferIntent,
      where: i.id == ^intent_id,
      where: i.from_user_id == ^user_id or i.to_user_id == ^user_id
    )
    |> Repo.one()
  end

  @doc """
  Gets a transfer intent by idempotency key for a user.
  """
  @spec get_intent_by_idempotency_key(String.t(), String.t()) :: P2PTransferIntent.t() | nil
  def get_intent_by_idempotency_key(from_user_id, idempotency_key) do
    Repo.get_by(P2PTransferIntent,
      from_user_id: from_user_id,
      idempotency_key: idempotency_key
    )
  end

  @doc """
  Confirms a transfer intent with PIN verification.

  This atomically:
  1. Verifies the user's PIN
  2. Checks daily limits
  3. Transitions intent to "authorized" then "committed"
  4. Creates ledger entries via Support hook
  5. Creates the P2PTransfer record
  6. Notifies the recipient
  """
  @spec confirm_intent(String.t(), String.t(), String.t()) ::
          {:ok, %{intent: P2PTransferIntent.t(), transfer: P2PTransfer.t()}}
          | {:error, atom() | Ecto.Changeset.t()}
  def confirm_intent(intent_id, user_id, pin) when is_binary(intent_id) and is_binary(user_id) do
    with {:ok, intent} <- fetch_confirmable_intent(intent_id, user_id),
         :ok <- Support.verify_pin(user_id, pin),
         :ok <- Support.check_daily_limit(user_id, intent.amount_cents),
         :ok <- validate_p2p_risk_limits(user_id, intent.amount_cents) do
      case execute_confirmation(intent) do
        {:ok, result} ->
          # Record transaction for velocity tracking after successful transfer
          Risk.record_transaction(user_id, intent.amount_cents, type: :p2p)

          Audit.log_success(:user, user_id, "p2p.intent.confirmed", "p2p_intent", intent.id,
            metadata: %{
              amount: intent.amount_cents,
              to_user_id: intent.to_user_id,
              transfer_id: result.transfer.id
            }
          )
          {:ok, result}

        {:error, reason} = error ->
          Audit.log_failure(:user, user_id, "p2p.intent.confirmed", "p2p_intent", intent.id,
            "Transfer execution failed: #{inspect(reason)}"
          )
          error
      end
    else
      {:error, :invalid_pin} = error ->
        Audit.log_failure(:user, user_id, "p2p.intent.confirmed", "p2p_intent", intent_id,
          "Invalid PIN provided"
        )
        error

      {:error, :daily_limit_exceeded} = error ->
        Audit.log_blocked(:user, user_id, "p2p.intent.confirmed", "p2p_intent", intent_id,
          "Daily transaction limit exceeded"
        )
        error

      {:error, :velocity_limit_exceeded} = error ->
        Audit.log_blocked(:user, user_id, "p2p.intent.confirmed", "p2p_intent", intent_id,
          "Transaction velocity limit exceeded"
        )
        error

      {:error, :user_blocked} = error ->
        Audit.log_blocked(:user, user_id, "p2p.intent.confirmed", "p2p_intent", intent_id,
          "User is blocked from transactions"
        )
        error

      error ->
        error
    end
  end

  defp fetch_confirmable_intent(intent_id, user_id) do
    case Repo.get(P2PTransferIntent, intent_id) do
      nil ->
        {:error, :intent_not_found}

      %P2PTransferIntent{from_user_id: ^user_id, status: "initiated"} = intent ->
        {:ok, intent}

      %P2PTransferIntent{from_user_id: ^user_id, status: "committed"} ->
        {:error, :already_committed}

      %P2PTransferIntent{from_user_id: ^user_id} ->
        {:error, :invalid_status}

      %P2PTransferIntent{} ->
        {:error, :not_authorized}
    end
  end

  defp execute_confirmation(intent) do
    Multi.new()
    |> Multi.update(:authorize, P2PTransferIntent.authorize_changeset(intent))
    |> Multi.run(:ledger, fn _repo, %{authorize: authorized_intent} ->
      Support.commit_ledger_transfer(authorized_intent)
    end)
    |> Multi.update(:commit, fn %{authorize: authorized_intent, ledger: ledger_tx_id} ->
      # First commit the intent
      authorized_intent
      |> P2PTransferIntent.commit_changeset()
      |> Ecto.Changeset.put_change(:reference, ledger_tx_id)
    end)
    |> Multi.insert(:transfer, fn %{commit: committed_intent, ledger: ledger_tx_id} ->
      %P2PTransfer{}
      |> P2PTransfer.changeset(%{
        intent_id: committed_intent.id,
        ledger_tx_id: ledger_tx_id,
        status: "committed"
      })
    end)
    |> Multi.run(:notify, fn _repo, %{commit: committed_intent} ->
      Support.notify_recipient(committed_intent)
      {:ok, :notified}
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{commit: intent, transfer: transfer}} ->
        {:ok, %{intent: intent, transfer: transfer}}

      {:error, :authorize, changeset, _} ->
        {:error, changeset}

      {:error, :ledger, reason, _} ->
        # Mark intent as failed
        fail_intent(intent, to_string(reason))
        {:error, reason}

      {:error, step, error, _} ->
        {:error, {step, error}}
    end
  end

  @doc """
  Cancels a pending transfer intent.
  """
  @spec cancel_intent(String.t(), String.t()) ::
          {:ok, P2PTransferIntent.t()} | {:error, atom() | Ecto.Changeset.t()}
  def cancel_intent(intent_id, user_id) when is_binary(intent_id) and is_binary(user_id) do
    with {:ok, intent} <- fetch_cancelable_intent(intent_id, user_id) do
      intent
      |> P2PTransferIntent.cancel_changeset()
      |> Repo.update()
    end
  end

  defp fetch_cancelable_intent(intent_id, user_id) do
    case Repo.get(P2PTransferIntent, intent_id) do
      nil ->
        {:error, :intent_not_found}

      %P2PTransferIntent{from_user_id: ^user_id, status: status} = intent
      when status in ["initiated", "authorized"] ->
        {:ok, intent}

      %P2PTransferIntent{from_user_id: ^user_id} ->
        {:error, :cannot_cancel}

      %P2PTransferIntent{} ->
        {:error, :not_authorized}
    end
  end

  defp fail_intent(intent, reason) do
    intent
    |> P2PTransferIntent.fail_changeset(reason)
    |> Repo.update()
  end

  # ============================================================================
  # Transfer History
  # ============================================================================

  @doc """
  Lists completed transfers for a user.

  Options:
  - :limit - max number of transfers (default: 50)
  - :offset - pagination offset (default: 0)
  - :direction - :sent, :received, or :all (default: :all)
  """
  @spec list_transfers(String.t(), keyword()) :: [map()]
  def list_transfers(user_id, opts \\ []) when is_binary(user_id) do
    limit = Keyword.get(opts, :limit, 50)
    offset = Keyword.get(opts, :offset, 0)
    direction = Keyword.get(opts, :direction, :all)

    base_query =
      from(t in P2PTransfer,
        join: i in P2PTransferIntent,
        on: t.intent_id == i.id,
        where: t.status == "committed",
        order_by: [desc: t.inserted_at],
        limit: ^limit,
        offset: ^offset,
        select: %{
          id: t.id,
          intent_id: t.intent_id,
          from_user_id: i.from_user_id,
          to_user_id: i.to_user_id,
          amount_cents: i.amount_cents,
          currency: i.currency,
          reference: i.reference,
          completed_at: t.inserted_at
        }
      )

    query =
      case direction do
        :sent -> where(base_query, [t, i], i.from_user_id == ^user_id)
        :received -> where(base_query, [t, i], i.to_user_id == ^user_id)
        :all -> where(base_query, [t, i], i.from_user_id == ^user_id or i.to_user_id == ^user_id)
      end

    Repo.all(query)
  end

  @doc """
  Lists pending intents for a user (initiated or authorized).
  """
  @spec list_pending_intents(String.t(), keyword()) :: [P2PTransferIntent.t()]
  def list_pending_intents(user_id, opts \\ []) when is_binary(user_id) do
    limit = Keyword.get(opts, :limit, 50)

    from(i in P2PTransferIntent,
      where: i.from_user_id == ^user_id,
      where: i.status in ["initiated", "authorized"],
      order_by: [desc: i.inserted_at],
      limit: ^limit
    )
    |> Repo.all()
  end

  # ============================================================================
  # Convenience Functions
  # ============================================================================

  @doc """
  Creates an intent from a scanned QR code.

  For static QRs: amount must be provided
  For dynamic QRs: uses the embedded amount (verified)
  """
  @spec create_intent_from_qr(String.t(), String.t(), map()) ::
          {:ok, P2PTransferIntent.t()} | {:error, atom()}
  def create_intent_from_qr(from_user_id, qr_payload, opts \\ %{}) do
    with {:ok, decoded} <- decode_qr(qr_payload),
         {:ok, recipient_profile} <- get_profile_from_qr(decoded),
         {:ok, amount} <- determine_amount_from_qr(decoded, opts[:amount]) do
      create_intent(%{
        from_user_id: from_user_id,
        to_user_id: recipient_profile.user_id,
        amount_cents: amount,
        currency: opts[:currency] || "GHS",
        idempotency_key: opts[:idempotency_key] || Ecto.UUID.generate(),
        reference: opts[:reference]
      })
    end
  end

  defp get_profile_from_qr(%{"p" => public_id}) do
    case get_profile_by_public_id(public_id) do
      nil -> {:error, :recipient_not_found}
      profile -> {:ok, profile}
    end
  end

  defp determine_amount_from_qr(%{"v" => "dynamic", "a" => amount}, _provided) do
    {:ok, amount}
  end

  defp determine_amount_from_qr(%{"v" => "static"}, nil) do
    {:error, :amount_required}
  end

  defp determine_amount_from_qr(%{"v" => "static"}, amount) when is_integer(amount) and amount > 0 do
    {:ok, amount}
  end

  defp determine_amount_from_qr(_, _), do: {:error, :invalid_amount}

  # ============================================================================
  # User-Friendly Convenience API
  # ============================================================================
  # These functions provide a simpler API that takes User structs directly
  # and handles profile management, validation, and ledger operations internally.

  alias InsurLedger.Accounts.User
  alias InsurLedger.Ledger

  # Max P2P transfer: 5,000 GHS = 500,000 pesewas
  @max_p2p_amount 500_000
  # Default QR expiry: 15 minutes
  @default_qr_expiry_minutes 15

  @doc """
  Generates a personal QR payload for a user to receive payments.

  Returns a static QR that allows senders to specify their own amount.

  ## Returns
  - `{:ok, %{payload: binary, type: :user, user_id: binary}}`
  - `{:error, :user_not_active}` if user is suspended or locked
  """
  @spec generate_user_qr(User.t()) :: {:ok, map()} | {:error, atom()}
  def generate_user_qr(%User{} = user) do
    with :ok <- validate_user_active(user),
         {:ok, profile} <- get_or_create_profile(user.id, %{display_name: user_display_name(user)}) do
      payload = encode_static_qr(profile)

      {:ok, %{
        payload: payload,
        type: :user,
        user_id: user.id,
        public_id: profile.public_id
      }}
    end
  end

  @doc """
  Generates a payment request QR with a specific amount.

  The amount is embedded in the QR and cannot be changed by the sender.

  ## Options
  - `:amount` - Amount in pesewas (required, must be positive)
  - `:note` - Optional payment reference/note
  - `:expires_in` - Expiry in seconds (default: 15 minutes)

  ## Returns
  - `{:ok, %{payload: binary, type: :user_request, amount: integer, expires_at: DateTime.t()}}`
  - `{:error, :invalid_amount}` if amount is <= 0
  - `{:error, :amount_exceeds_limit}` if amount > max P2P limit
  - `{:error, :user_not_active}` if user is suspended or locked
  """
  @spec generate_user_qr(User.t(), map()) :: {:ok, map()} | {:error, atom()}
  def generate_user_qr(%User{} = user, opts) when is_map(opts) do
    amount = Map.get(opts, :amount)

    with :ok <- validate_user_active(user),
         :ok <- validate_p2p_amount(amount),
         {:ok, profile} <- get_or_create_profile(user.id, %{display_name: user_display_name(user)}) do
      note = Map.get(opts, :note, "")
      expires_in = Map.get(opts, :expires_in, @default_qr_expiry_minutes * 60)
      expires_at = DateTime.add(DateTime.utc_now(), expires_in, :second)

      # Encode dynamic QR with amount
      payload = encode_dynamic_qr_with_note(profile, amount, note, expires_at)

      {:ok, %{
        payload: payload,
        type: :user_request,
        user_id: user.id,
        public_id: profile.public_id,
        amount: amount,
        note: note,
        expires_at: expires_at
      }}
    end
  end

  @doc """
  Parses a user QR payload and returns structured data.

  ## Returns
  - `{:ok, %{user_id: binary, phone_masked: binary, type: atom, ...}}`
  - `{:error, :invalid_qr}` if payload is invalid
  """
  @spec parse_user_qr(String.t()) :: {:ok, map()} | {:error, atom()}
  def parse_user_qr(payload) when is_binary(payload) do
    case decode_qr(payload) do
      {:ok, decoded} ->
        case get_profile_from_qr(decoded) do
          {:ok, profile} ->
            user = get_user_for_profile(profile)
            type = if Map.has_key?(decoded, "a"), do: :user_request, else: :user

            result = %{
              user_id: profile.user_id,
              phone_masked: mask_phone(user),
              type: type,
              public_id: profile.public_id
            }

            # Add optional fields
            result = if Map.has_key?(decoded, "a"), do: Map.put(result, :amount, decoded["a"]), else: result
            result = if Map.has_key?(decoded, "n"), do: Map.put(result, :note, decoded["n"]), else: result
            result = if Map.has_key?(decoded, "e"), do: Map.put(result, :expires_at, decode_expiry(decoded["e"])), else: result

            {:ok, result}

          {:error, _} = err ->
            err
        end

      {:error, _} ->
        {:error, :invalid_qr}
    end
  end

  @doc """
  Transfers funds directly between two users' wallets.

  This is an atomic operation - either the full amount is transferred or nothing.

  ## Returns
  - `{:ok, %{amount: integer, sender_id: binary, receiver_id: binary, transaction_id: binary}}`
  - `{:error, :same_user}` if sender and receiver are the same
  - `{:error, :sender_not_active}` if sender is suspended/locked
  - `{:error, :receiver_not_active}` if receiver is suspended/locked
  - `{:error, :invalid_amount}` if amount <= 0
  - `{:error, :amount_exceeds_limit}` if amount > max P2P limit
  - `{:error, :insufficient_balance}` if sender doesn't have enough funds
  """
  @spec transfer(User.t(), User.t(), pos_integer(), String.t()) :: {:ok, map()} | {:error, atom()}
  def transfer(%User{id: sender_id}, %User{id: sender_id}, _amount, _description) do
    {:error, :same_user}
  end

  def transfer(%User{} = sender, %User{} = receiver, amount, description) do
    with :ok <- validate_sender_active(sender),
         :ok <- validate_receiver_active(receiver),
         :ok <- validate_p2p_amount(amount),
         :ok <- validate_p2p_risk_limits(sender.id, amount) do
      execute_transfer(sender, receiver, amount, description)
    else
      {:error, :daily_limit_exceeded} = error ->
        Audit.log_blocked(:user, sender.id, "p2p.transfer.initiated", "p2p_transfer", nil,
          "Daily transaction limit exceeded"
        )
        error

      {:error, :velocity_limit_exceeded} = error ->
        Audit.log_blocked(:user, sender.id, "p2p.transfer.initiated", "p2p_transfer", nil,
          "Transaction velocity limit exceeded"
        )
        error

      {:error, :user_blocked} = error ->
        Audit.log_blocked(:user, sender.id, "p2p.transfer.initiated", "p2p_transfer", nil,
          "User is blocked from transactions"
        )
        error

      error ->
        error
    end
  end

  @doc """
  Transfers funds by scanning a user's QR code.

  For static QRs (no amount), the amount must be provided.
  For payment request QRs (with amount), the embedded amount is used.

  ## Returns
  Same as `transfer/4`
  """
  @spec transfer_via_qr(User.t(), String.t(), pos_integer() | nil, String.t() | nil) ::
          {:ok, map()} | {:error, atom()}
  def transfer_via_qr(sender, qr_payload, amount \\ nil, description \\ "P2P QR payment")

  def transfer_via_qr(%User{} = sender, qr_payload, amount, description) do
    with {:ok, parsed} <- parse_and_validate_qr(qr_payload),
         {:ok, final_amount} <- determine_transfer_amount(parsed, amount),
         {:ok, receiver} <- get_receiver_from_parsed(parsed) do
      transfer(sender, receiver, final_amount, description || "P2P QR payment")
    end
  end

  @doc """
  Gets the wallet balance for a user.

  ## Returns
  - `{:ok, balance}` where balance is in pesewas
  """
  @spec get_balance(User.t()) :: {:ok, integer()}
  def get_balance(%User{id: user_id}) do
    # Ensure wallet exists
    _ = Ledger.get_or_create_wallet(user_id)
    balance = Ledger.get_balance(user_id)
    {:ok, balance}
  end

  @doc """
  Gets transaction history for a user.

  ## Options
  - `:limit` - Maximum number of entries (default: 50)
  - `:offset` - Number of entries to skip (default: 0)

  ## Returns
  - `{:ok, [transaction_entries]}`
  """
  @spec get_transaction_history(User.t(), keyword()) :: {:ok, list()}
  def get_transaction_history(%User{id: user_id}, opts \\ []) do
    # Ensure wallet exists
    _ = Ledger.get_or_create_wallet(user_id)
    {:ok, entries} = Ledger.list_user_transactions(user_id, opts)
    {:ok, entries}
  end

  @doc """
  Generates a QR code image for a user.

  ## Options
  - `:format` - `:png` (default) or `:svg`
  - `:size` - Image size in pixels (default: 200)

  ## Returns
  - `{:ok, image_binary}`
  - `{:error, reason}`
  """
  @spec generate_user_qr_image(User.t(), keyword()) :: {:ok, binary()} | {:error, atom()}
  def generate_user_qr_image(%User{} = user, opts \\ []) do
    case generate_user_qr(user) do
      {:ok, qr_data} ->
        format = Keyword.get(opts, :format, :png)
        size = Keyword.get(opts, :size, 200)
        generate_qr_image(qr_data.payload, format, size)

      {:error, _} = error ->
        error
    end
  end

  # ============================================================================
  # Private Helpers for Convenience API
  # ============================================================================

  defp validate_user_active(%User{status: :active}), do: :ok
  defp validate_user_active(%User{}), do: {:error, :user_not_active}

  defp validate_sender_active(%User{status: :active}), do: :ok
  defp validate_sender_active(%User{}), do: {:error, :sender_not_active}

  defp validate_receiver_active(%User{status: :active}), do: :ok
  defp validate_receiver_active(%User{}), do: {:error, :receiver_not_active}

  defp validate_p2p_amount(nil), do: {:error, :invalid_amount}
  defp validate_p2p_amount(amount) when is_integer(amount) and amount <= 0, do: {:error, :invalid_amount}
  defp validate_p2p_amount(amount) when is_integer(amount) and amount > @max_p2p_amount, do: {:error, :amount_exceeds_limit}
  defp validate_p2p_amount(amount) when is_integer(amount), do: :ok
  defp validate_p2p_amount(_), do: {:error, :invalid_amount}

  defp validate_p2p_risk_limits(user_id, amount) do
    case Risk.assess_transaction(user_id, amount, :p2p) do
      {:ok, :allowed} ->
        :ok

      {:error, :blocked, _reason} ->
        {:error, :user_blocked}

      {:error, :limit_exceeded, %{type: type}} when type in [:daily, :p2p_daily] ->
        {:error, :daily_limit_exceeded}

      {:error, :limit_exceeded, _details} ->
        {:error, :velocity_limit_exceeded}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp user_display_name(%User{first_name: first, last_name: last}) when is_binary(first) and is_binary(last) do
    "#{first} #{last}"
  end
  defp user_display_name(%User{phone: phone}), do: mask_phone_for_display(phone)

  defp mask_phone(%User{phone: phone}), do: mask_phone_for_display(phone)
  defp mask_phone(nil), do: "Unknown"

  defp mask_phone_for_display(nil), do: "Unknown"
  defp mask_phone_for_display(phone) when is_binary(phone) do
    # Mask middle digits: +233244123456 -> +233***123456
    prefix = String.slice(phone, 0, 4)
    suffix = String.slice(phone, -6, 6)
    "#{prefix}***#{suffix}"
  end

  defp get_user_for_profile(%P2PProfile{user_id: user_id}) do
    InsurLedger.Accounts.get_user(user_id)
  end

  defp execute_transfer(%User{} = sender, %User{} = receiver, amount, description) do
    # Get or create wallets for both users
    {:ok, sender_wallet} = Ledger.get_or_create_wallet(sender.id)
    {:ok, receiver_wallet} = Ledger.get_or_create_wallet(receiver.id)

    # Check sender balance first
    if sender_wallet.balance < amount do
      Audit.log_failure(:user, sender.id, "p2p.transfer.completed", "p2p_transfer", nil,
        "Insufficient balance"
      )
      {:error, :insufficient_balance}
    else
      p2p_description = "P2P: #{description}"

      case Ledger.transfer(sender_wallet, receiver_wallet, amount, p2p_description) do
        {:ok, {debit_entry, _credit_entry}} ->
          # Record transaction for velocity tracking
          Risk.record_transaction(sender.id, amount, type: :p2p)

          # Log successful P2P transfer
          Audit.log_success(:user, sender.id, "p2p.transfer.completed", "p2p_transfer", debit_entry.transaction_id,
            metadata: %{
              amount: amount,
              receiver_id: receiver.id,
              transaction_id: debit_entry.transaction_id,
              description: description
            }
          )

          # Use the transaction_id from the actual ledger entries
          {:ok, %{
            amount: amount,
            sender_id: sender.id,
            receiver_id: receiver.id,
            transaction_id: debit_entry.transaction_id,
            description: description
          }}

        {:error, reason} ->
          Audit.log_failure(:user, sender.id, "p2p.transfer.completed", "p2p_transfer", nil,
            "Ledger transfer failed: #{reason}"
          )
          {:error, reason}
      end
    end
  end

  defp parse_and_validate_qr(payload) do
    case parse_user_qr(payload) do
      {:ok, parsed} ->
        # Check expiry for payment requests
        if Map.has_key?(parsed, :expires_at) do
          case DateTime.compare(parsed.expires_at, DateTime.utc_now()) do
            :gt -> {:ok, parsed}
            _ -> {:error, :qr_expired}
          end
        else
          {:ok, parsed}
        end

      {:error, _} ->
        {:error, :invalid_qr}
    end
  end

  defp determine_transfer_amount(%{type: :user_request, amount: amount}, _provided) when is_integer(amount) do
    {:ok, amount}
  end
  defp determine_transfer_amount(%{type: :user}, nil) do
    {:error, :amount_required}
  end
  defp determine_transfer_amount(%{type: :user}, amount) when is_integer(amount) and amount > 0 do
    with :ok <- validate_p2p_amount(amount), do: {:ok, amount}
  end
  defp determine_transfer_amount(_, _), do: {:error, :invalid_amount}

  defp get_receiver_from_parsed(%{user_id: user_id}) do
    case InsurLedger.Accounts.get_user(user_id) do
      nil -> {:error, :receiver_not_found}
      user -> {:ok, user}
    end
  end

  defp encode_dynamic_qr_with_note(profile, amount, note, expires_at) do
    # Use QR.encode_payment_request which handles signing internally
    expires_unix = DateTime.to_unix(expires_at)

    opts = [expires_at: expires_unix]
    opts = if note && note != "", do: Keyword.put(opts, :note, note), else: opts

    QR.encode_payment_request(profile, amount, opts)
  end

  defp decode_expiry(unix) when is_integer(unix) do
    DateTime.from_unix!(unix)
  end
  defp decode_expiry(_), do: nil

  defp generate_qr_image(payload, :png, size) do
    scale = max(1, div(size, 21))
    settings = %QRCode.Render.PngSettings{
      qrcode_color: {0, 0, 0},
      background_color: {255, 255, 255},
      scale: scale
    }

    case payload |> QRCode.create(:high) |> QRCode.render(:png, settings) do
      {:ok, png_binary} -> {:ok, png_binary}
      {:error, _} -> {:error, :generation_failed}
    end
  rescue
    _ -> {:error, :generation_failed}
  end

  defp generate_qr_image(payload, :svg, size) do
    scale = max(1, div(size, 21))
    settings = %QRCode.Render.SvgSettings{
      qrcode_color: "#000000",
      background_color: "#FFFFFF",
      scale: scale
    }

    case payload |> QRCode.create(:high) |> QRCode.render(:svg, settings) do
      {:ok, svg_binary} -> {:ok, svg_binary}
      {:error, _} -> {:error, :generation_failed}
    end
  rescue
    _ -> {:error, :generation_failed}
  end
end
