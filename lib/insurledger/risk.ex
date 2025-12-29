defmodule InsurLedger.Risk do
  @moduledoc """
  Risk management context for transaction limits and fraud prevention.

  Provides functions for:
  - Managing per-user transaction limits
  - Tracking velocity (transaction volume over time)
  - Managing blocked entities
  - Assessing transaction risk

  ## Risk Assessment Flow

  1. Check if any entities are blocked (phone, device, IP, user)
  2. Check if transaction exceeds per-user limits
  3. Check velocity windows (daily/weekly/monthly)
  4. Calculate risk score based on patterns

  ## Usage

      # Check if a transaction is allowed
      case Risk.assess_transaction(user_id, amount, :p2p) do
        {:ok, :allowed} -> proceed with transaction
        {:error, :blocked, reason} -> block transaction
        {:error, :limit_exceeded, details} -> show limit info
      end
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Risk.{Limit, VelocityWindow, BlockedEntity}

  @type transaction_type :: :p2p | :merchant | :cross_border
  @type risk_result :: {:ok, :allowed} | {:error, atom(), String.t() | map()}

  # ============================================================================
  # Risk Limits Management
  # ============================================================================

  @doc """
  Gets or creates risk limits for a user.
  """
  @spec get_or_create_limits(binary()) :: {:ok, Limit.t()}
  def get_or_create_limits(user_id) do
    case Repo.get_by(Limit, user_id: user_id) do
      nil ->
        %Limit{}
        |> Limit.changeset(%{user_id: user_id})
        |> Repo.insert()

      limit ->
        {:ok, limit}
    end
  end

  @doc """
  Gets risk limits for a user. Returns nil if not found.
  """
  @spec get_limits(binary()) :: Limit.t() | nil
  def get_limits(user_id) do
    Repo.get_by(Limit, user_id: user_id)
  end

  @doc """
  Updates risk limits for a user.
  """
  @spec update_limits(Limit.t(), map()) :: {:ok, Limit.t()} | {:error, Ecto.Changeset.t()}
  def update_limits(%Limit{} = limit, attrs) do
    limit
    |> Limit.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Applies an admin override to user limits.
  """
  @spec apply_override(Limit.t(), Decimal.t(), String.t(), DateTime.t() | nil) ::
          {:ok, Limit.t()} | {:error, Ecto.Changeset.t()}
  def apply_override(%Limit{} = limit, multiplier, reason, expires_at \\ nil) do
    limit
    |> Limit.override_changeset(%{
      limit_multiplier: multiplier,
      override_reason: reason,
      override_expires_at: expires_at
    })
    |> Repo.update()
  end

  @doc """
  Clears an admin override.
  """
  @spec clear_override(Limit.t()) :: {:ok, Limit.t()} | {:error, Ecto.Changeset.t()}
  def clear_override(%Limit{} = limit) do
    limit
    |> Ecto.Changeset.change(%{
      limit_multiplier: Decimal.new("1.0"),
      override_reason: nil,
      override_expires_at: nil
    })
    |> Repo.update()
  end

  # ============================================================================
  # Velocity Tracking
  # ============================================================================

  @doc """
  Records a transaction in velocity windows.
  Updates or creates daily, weekly, and monthly windows atomically.

  ## Options

  - `:type` - Transaction type (:p2p, :merchant, :cross_border)
  - `:recipient` - Recipient identifier for unique recipient tracking
  """
  @spec record_transaction(binary(), pos_integer(), keyword()) :: :ok
  def record_transaction(user_id, amount, opts \\ []) do
    transaction_type = Keyword.get(opts, :type, :merchant)
    recipient = Keyword.get(opts, :recipient)
    windows = VelocityWindow.current_window_keys()

    Repo.transaction(fn ->
      for {window_type, window_key} <- windows do
        upsert_velocity_window(user_id, window_type, window_key, amount, transaction_type, recipient)
      end
    end)

    :ok
  end

  defp upsert_velocity_window(user_id, window_type, window_key, amount, transaction_type, recipient) do
    # Try to get existing window
    existing =
      from(v in VelocityWindow,
        where: v.user_id == ^user_id and v.window_type == ^to_string(window_type) and v.window_key == ^window_key,
        lock: "FOR UPDATE"
      )
      |> Repo.one()

    case existing do
      nil ->
        # Create new window
        attrs = build_velocity_attrs(user_id, window_type, window_key, amount, transaction_type, recipient)
        %VelocityWindow{}
        |> VelocityWindow.changeset(attrs)
        |> Repo.insert!()

      window ->
        # Update existing window
        updates = build_velocity_updates(window, amount, transaction_type, recipient)
        window
        |> VelocityWindow.increment_changeset(updates)
        |> Repo.update!()
    end
  end

  defp build_velocity_attrs(user_id, window_type, window_key, amount, transaction_type, recipient) do
    base = %{
      user_id: user_id,
      window_type: to_string(window_type),
      window_key: window_key,
      total_amount: amount,
      transaction_count: 1,
      largest_transaction: amount,
      unique_recipients: if(recipient, do: [recipient], else: [])
    }

    case transaction_type do
      :p2p -> Map.merge(base, %{p2p_amount: amount, p2p_count: 1})
      :cross_border -> Map.merge(base, %{cross_border_amount: amount, cross_border_count: 1})
      _ -> base
    end
  end

  defp build_velocity_updates(window, amount, transaction_type, recipient) do
    unique_recipients =
      if recipient && recipient not in window.unique_recipients do
        [recipient | window.unique_recipients]
      else
        window.unique_recipients
      end

    base = %{
      total_amount: window.total_amount + amount,
      transaction_count: window.transaction_count + 1,
      largest_transaction: max(window.largest_transaction, amount),
      unique_recipients: unique_recipients
    }

    case transaction_type do
      :p2p ->
        Map.merge(base, %{
          p2p_amount: window.p2p_amount + amount,
          p2p_count: window.p2p_count + 1
        })

      :cross_border ->
        Map.merge(base, %{
          cross_border_amount: window.cross_border_amount + amount,
          cross_border_count: window.cross_border_count + 1
        })

      _ ->
        base
    end
  end

  @doc """
  Gets current velocity windows for a user.
  """
  @spec get_velocity(binary()) :: map()
  def get_velocity(user_id) do
    windows = VelocityWindow.current_window_keys()

    from(v in VelocityWindow,
      where:
        v.user_id == ^user_id and
          ((v.window_type == "daily" and v.window_key == ^windows.daily) or
             (v.window_type == "weekly" and v.window_key == ^windows.weekly) or
             (v.window_type == "monthly" and v.window_key == ^windows.monthly))
    )
    |> Repo.all()
    |> Map.new(fn w -> {String.to_atom(w.window_type), w} end)
  end

  # ============================================================================
  # Blocked Entities Management
  # ============================================================================

  @doc """
  Blocks an entity (phone, device, IP, or user).

  ## Options

  - `:blocked_by` - User ID of admin who created the block
  - `:expires_at` - DateTime when the block expires (nil for permanent)
  """
  @spec block_entity(String.t(), String.t(), String.t(), keyword()) ::
          {:ok, BlockedEntity.t()} | {:error, Ecto.Changeset.t()}
  def block_entity(entity_type, entity_value, reason, opts \\ []) do
    %BlockedEntity{}
    |> BlockedEntity.changeset(%{
      entity_type: entity_type,
      entity_value: entity_value,
      reason: reason,
      blocked_by: Keyword.get(opts, :blocked_by),
      expires_at: Keyword.get(opts, :expires_at)
    })
    |> Repo.insert(on_conflict: :nothing)
  end

  @doc """
  Unblocks an entity.
  """
  @spec unblock_entity(String.t(), String.t()) :: {:ok, integer()}
  def unblock_entity(entity_type, entity_value) do
    {count, _} =
      from(b in BlockedEntity,
        where: b.entity_type == ^entity_type and b.entity_value == ^entity_value
      )
      |> Repo.delete_all()

    {:ok, count}
  end

  @doc """
  Checks if an entity is blocked.
  """
  @spec blocked?(String.t(), String.t()) :: boolean()
  def blocked?(entity_type, entity_value) do
    from(b in BlockedEntity,
      where:
        b.entity_type == ^entity_type and
          b.entity_value == ^entity_value and
          (is_nil(b.expires_at) or b.expires_at > ^DateTime.utc_now())
    )
    |> Repo.exists?()
  end

  @doc """
  Checks multiple entities at once. Returns the first blocked entity found.
  """
  @spec find_blocked([{String.t(), String.t()}]) :: BlockedEntity.t() | nil
  def find_blocked(entities) when is_list(entities) do
    conditions =
      entities
      |> Enum.map(fn {type, value} ->
        dynamic([b], b.entity_type == ^type and b.entity_value == ^value)
      end)
      |> Enum.reduce(fn condition, acc -> dynamic([b], ^condition or ^acc) end)

    from(b in BlockedEntity,
      where: ^conditions,
      where: is_nil(b.expires_at) or b.expires_at > ^DateTime.utc_now(),
      limit: 1
    )
    |> Repo.one()
  end

  @doc """
  Lists all blocked entities, optionally filtered by type.
  """
  @spec list_blocked(keyword()) :: [BlockedEntity.t()]
  def list_blocked(opts \\ []) do
    entity_type = Keyword.get(opts, :type)
    include_expired = Keyword.get(opts, :include_expired, false)

    query = from(b in BlockedEntity, order_by: [desc: b.inserted_at])

    query = if entity_type, do: where(query, [b], b.entity_type == ^entity_type), else: query

    query =
      if include_expired do
        query
      else
        where(query, [b], is_nil(b.expires_at) or b.expires_at > ^DateTime.utc_now())
      end

    Repo.all(query)
  end

  @doc """
  Cleans up expired blocks.
  """
  @spec cleanup_expired_blocks() :: {:ok, integer()}
  def cleanup_expired_blocks do
    {count, _} =
      from(b in BlockedEntity,
        where: not is_nil(b.expires_at) and b.expires_at <= ^DateTime.utc_now()
      )
      |> Repo.delete_all()

    {:ok, count}
  end

  # ============================================================================
  # Risk Assessment
  # ============================================================================

  @doc """
  Assesses whether a transaction should be allowed.

  Performs comprehensive risk checks:
  1. Entity blocklist check
  2. Single transaction limit check
  3. Velocity limit checks (daily/weekly/monthly)
  4. P2P or cross-border specific limits

  ## Options

  - `:ip` - IP address to check
  - `:device` - Device fingerprint to check
  - `:phone` - Phone number to check
  """
  @spec assess_transaction(binary(), pos_integer(), transaction_type(), keyword()) :: risk_result()
  def assess_transaction(user_id, amount, transaction_type, opts \\ []) do
    with :ok <- check_blocked_entities(user_id, opts),
         {:ok, limits} <- get_or_create_limits(user_id),
         :ok <- check_single_limit(limits, amount, transaction_type),
         velocity <- get_velocity(user_id),
         :ok <- check_velocity_limits(limits, velocity, amount, transaction_type) do
      {:ok, :allowed}
    end
  end

  defp check_blocked_entities(user_id, opts) do
    entities = [
      {"user", user_id},
      {"ip", Keyword.get(opts, :ip)},
      {"device", Keyword.get(opts, :device)},
      {"phone", Keyword.get(opts, :phone)}
    ]
    |> Enum.reject(fn {_, v} -> is_nil(v) end)

    case find_blocked(entities) do
      nil -> :ok
      blocked -> {:error, :blocked, blocked.reason}
    end
  end

  defp check_single_limit(limits, amount, :p2p) do
    effective = Limit.effective_limit(limits, :p2p_single_limit)

    if amount <= effective do
      :ok
    else
      {:error, :limit_exceeded, %{type: :p2p_single, limit: effective, requested: amount}}
    end
  end

  defp check_single_limit(limits, amount, _type) do
    effective = Limit.effective_limit(limits, :single_transaction_limit)

    if amount <= effective do
      :ok
    else
      {:error, :limit_exceeded, %{type: :single_transaction, limit: effective, requested: amount}}
    end
  end

  defp check_velocity_limits(limits, velocity, amount, transaction_type) do
    checks = [
      {:daily_limit, :daily, :total_amount},
      {:weekly_limit, :weekly, :total_amount},
      {:monthly_limit, :monthly, :total_amount}
    ]

    # Add type-specific checks
    checks =
      case transaction_type do
        :p2p ->
          [{:p2p_daily_limit, :daily, :p2p_amount} | checks]

        :cross_border ->
          [
            {:cross_border_daily_limit, :daily, :cross_border_amount},
            {:cross_border_monthly_limit, :monthly, :cross_border_amount}
            | checks
          ]

        _ ->
          checks
      end

    # Add count checks
    checks = [
      {:daily_transaction_count, :daily, :transaction_count},
      {:weekly_transaction_count, :weekly, :transaction_count}
      | checks
    ]

    Enum.reduce_while(checks, :ok, fn {limit_field, window_type, velocity_field}, :ok ->
      effective_limit = Limit.effective_limit(limits, limit_field)
      window = Map.get(velocity, window_type)

      current_value =
        if window do
          Map.get(window, velocity_field, 0)
        else
          0
        end

      # For count fields, check if adding 1 exceeds
      # For amount fields, check if adding amount exceeds
      additional = if velocity_field == :transaction_count, do: 1, else: amount
      new_value = current_value + additional

      if new_value <= effective_limit do
        {:cont, :ok}
      else
        {:halt,
         {:error, :limit_exceeded,
          %{
            type: limit_field,
            limit: effective_limit,
            current: current_value,
            requested: additional
          }}}
      end
    end)
  end

  @doc """
  Calculates a simple risk score for a transaction.
  Returns a float between 0.0 (low risk) and 1.0 (high risk).

  ## Risk Factors

  - New device
  - High velocity (approaching limits)
  - Large transaction
  - Cross-border
  - Multiple unique recipients
  """
  @spec calculate_risk_score(binary(), pos_integer(), transaction_type(), keyword()) :: float()
  def calculate_risk_score(user_id, amount, transaction_type, opts \\ []) do
    {:ok, limits} = get_or_create_limits(user_id)
    velocity = get_velocity(user_id)

    factors = [
      # New device factor (0.0 or 0.2)
      if(Keyword.get(opts, :new_device, false), do: 0.2, else: 0.0),

      # Cross-border factor
      if(transaction_type == :cross_border, do: 0.15, else: 0.0),

      # Amount factor (relative to single limit)
      amount_factor(limits, amount, transaction_type),

      # Velocity factor (how close to daily limit)
      velocity_factor(limits, velocity, transaction_type),

      # Unique recipients factor
      recipients_factor(velocity)
    ]

    # Sum and cap at 1.0
    min(Enum.sum(factors), 1.0)
  end

  defp amount_factor(limits, amount, :p2p) do
    limit = Limit.effective_limit(limits, :p2p_single_limit)
    ratio = amount / limit
    ratio * 0.25  # Max 0.25 contribution
  end

  defp amount_factor(limits, amount, _type) do
    limit = Limit.effective_limit(limits, :single_transaction_limit)
    ratio = amount / limit
    ratio * 0.25
  end

  defp velocity_factor(limits, velocity, :p2p) do
    daily = Map.get(velocity, :daily)
    if daily do
      limit = Limit.effective_limit(limits, :p2p_daily_limit)
      ratio = daily.p2p_amount / limit
      ratio * 0.3  # Max 0.3 contribution
    else
      0.0
    end
  end

  defp velocity_factor(limits, velocity, _type) do
    daily = Map.get(velocity, :daily)
    if daily do
      limit = Limit.effective_limit(limits, :daily_limit)
      ratio = daily.total_amount / limit
      ratio * 0.3
    else
      0.0
    end
  end

  defp recipients_factor(velocity) do
    daily = Map.get(velocity, :daily)
    if daily do
      count = length(daily.unique_recipients)
      # More than 10 unique recipients in a day is suspicious
      min(count / 50, 0.1)  # Max 0.1 contribution
    else
      0.0
    end
  end
end
