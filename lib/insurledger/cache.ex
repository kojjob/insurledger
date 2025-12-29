defmodule InsurLedger.Cache do
  @moduledoc """
  Centralized caching layer for high-throughput operations.

  Uses Cachex (ETS-backed) for in-memory caching, enabling 1M+ concurrent
  users without external dependencies like Redis.

  ## Cache Instances

  - `:insurledger_terminals` - Terminal/merchant lookups (hot path for payments)
  - `:insurledger_sessions` - User session data
  - `:insurledger_rate_limits` - Rate limiting counters

  ## Performance Characteristics

  - Read: ~1-5μs (vs ~1-5ms for DB)
  - Write: ~5-10μs
  - Memory: ~500 bytes per cached terminal
  - Capacity: 100K terminals ≈ 50MB RAM

  ## TTL Strategy

  - Terminals: 5 minutes (merchants don't change often)
  - Sessions: 30 minutes (aligned with JWT expiry)
  - Rate limits: 1 minute windows
  """

  require Logger

  # Cache names
  @terminal_cache :insurledger_terminals
  @session_cache :insurledger_sessions

  # TTLs in milliseconds
  @terminal_ttl :timer.minutes(5)
  @session_ttl :timer.minutes(30)

  # ============================================================================
  # Terminal Cache (Hot Path for Payments)
  # ============================================================================

  @doc """
  Gets terminal with merchant data from cache, falling back to database.

  This is the primary optimization for the payment hot path. A cache hit
  saves a 3-table JOIN query.

  ## Returns
  - `{:ok, %{terminal: t, location: l, merchant: m}}` - Cached or fresh data
  - `{:error, reason}` - Terminal not found or inactive

  ## Examples

      iex> InsurLedger.Cache.get_terminal_with_merchant("TRM_abc123")
      {:ok, %{terminal: %Terminal{}, location: %Location{}, merchant: %Merchant{}}}
  """
  def get_terminal_with_merchant(terminal_id) do
    cache_key = {:terminal, terminal_id}

    case Cachex.get(@terminal_cache, cache_key) do
      {:ok, nil} ->
        # Cache miss - fetch from DB and cache
        fetch_and_cache_terminal(terminal_id, cache_key)

      {:ok, {:error, _reason} = error} ->
        # Cached error (terminal not found, inactive, etc.)
        error

      {:ok, result} ->
        # Cache hit!
        {:ok, result}

      {:error, reason} ->
        # Cache error - fall back to DB
        Logger.warning("[Cache] Terminal cache error: #{inspect(reason)}, falling back to DB")
        InsurLedger.Merchants.get_terminal_with_merchant(terminal_id)
    end
  end

  defp fetch_and_cache_terminal(terminal_id, cache_key) do
    result = InsurLedger.Merchants.get_terminal_with_merchant(terminal_id)

    # Cache both success and certain error types
    case result do
      {:ok, data} ->
        Cachex.put(@terminal_cache, cache_key, data, ttl: @terminal_ttl)
        {:ok, data}

      {:error, :not_found} = error ->
        # Cache not_found for shorter period (terminal might be created)
        Cachex.put(@terminal_cache, cache_key, error, ttl: :timer.seconds(30))
        error

      {:error, :terminal_inactive} = error ->
        # Cache inactive status (might change, shorter TTL)
        Cachex.put(@terminal_cache, cache_key, error, ttl: :timer.minutes(1))
        error

      {:error, :merchant_suspended} = error ->
        # Cache suspended status (might change)
        Cachex.put(@terminal_cache, cache_key, error, ttl: :timer.minutes(1))
        error
    end
  end

  @doc """
  Invalidates cached terminal data.

  Call this when terminal or merchant status changes.

  ## Examples

      iex> InsurLedger.Cache.invalidate_terminal("TRM_abc123")
      :ok
  """
  def invalidate_terminal(terminal_id) do
    cache_key = {:terminal, terminal_id}
    Cachex.del(@terminal_cache, cache_key)
    :ok
  end

  @doc """
  Invalidates all terminals for a merchant.

  Call this when merchant status changes (suspend/reactivate).
  """
  def invalidate_merchant_terminals(merchant_id) do
    # For merchant suspension, we iterate terminal cache and clear matching entries
    # This is O(n) but merchant suspensions are rare events
    # In Cachex v4, we use stream!/1 and filter by checking cached values
    @terminal_cache
    |> Cachex.stream!()
    |> Stream.filter(fn {:entry, _key, _expiry, _modified, value} ->
      case value do
        %{merchant: %{id: ^merchant_id}} -> true
        _ -> false
      end
    end)
    |> Enum.each(fn {:entry, key, _, _, _} ->
      Cachex.del(@terminal_cache, key)
    end)

    :ok
  rescue
    _ -> :ok
  end

  # ============================================================================
  # Session Cache
  # ============================================================================

  @doc """
  Caches user session data for fast authentication checks.

  ## Examples

      iex> InsurLedger.Cache.put_session("user_123", %{user_id: 123, device_id: "abc"})
      :ok
  """
  def put_session(session_key, session_data) do
    Cachex.put(@session_cache, session_key, session_data, ttl: @session_ttl)
    :ok
  end

  @doc """
  Gets cached session data.

  ## Returns
  - `{:ok, session_data}` - Cache hit
  - `{:ok, nil}` - Cache miss

  ## Examples

      iex> InsurLedger.Cache.get_session("user_123")
      {:ok, %{user_id: 123, device_id: "abc"}}
  """
  def get_session(session_key) do
    Cachex.get(@session_cache, session_key)
  end

  @doc """
  Invalidates a session (logout, device revocation).
  """
  def invalidate_session(session_key) do
    Cachex.del(@session_cache, session_key)
    :ok
  end

  # ============================================================================
  # Cache Statistics
  # ============================================================================

  @doc """
  Returns cache statistics for monitoring.

  ## Examples

      iex> InsurLedger.Cache.stats()
      %{
        terminals: %{size: 1000, hits: 50000, misses: 100},
        sessions: %{size: 5000, hits: 100000, misses: 500}
      }
  """
  def stats do
    %{
      terminals: get_cache_stats(@terminal_cache),
      sessions: get_cache_stats(@session_cache)
    }
  end

  defp get_cache_stats(cache_name) do
    case Cachex.stats(cache_name) do
      {:ok, stats} ->
        %{
          size: stats[:size] || 0,
          hits: stats[:hits] || 0,
          misses: stats[:misses] || 0,
          hit_rate: calculate_hit_rate(stats[:hits], stats[:misses])
        }

      {:error, _} ->
        %{size: 0, hits: 0, misses: 0, hit_rate: 0.0}
    end
  end

  defp calculate_hit_rate(nil, _), do: 0.0
  defp calculate_hit_rate(_, nil), do: 0.0
  defp calculate_hit_rate(hits, misses) when hits + misses == 0, do: 0.0
  defp calculate_hit_rate(hits, misses), do: Float.round(hits / (hits + misses) * 100, 2)

  # ============================================================================
  # Warmup Functions
  # ============================================================================

  @doc """
  Warms the terminal cache with active terminals.

  Call this on application startup for frequently-used terminals.
  Limits to most recently used terminals to avoid memory bloat.

  ## Options
  - `:limit` - Maximum terminals to warm (default: 1000)
  """
  def warm_terminal_cache(opts \\ []) do
    limit = Keyword.get(opts, :limit, 1000)

    Logger.info("[Cache] Warming terminal cache with up to #{limit} terminals...")

    # Get active terminals ordered by recent activity
    import Ecto.Query

    query =
      from t in InsurLedger.Merchants.Terminal,
        join: l in assoc(t, :location),
        join: m in assoc(l, :merchant),
        where: t.status == :active and m.status == :active,
        order_by: [desc: t.updated_at],
        limit: ^limit,
        select: t.terminal_id

    terminal_ids = InsurLedger.Repo.all(query)

    # Warm cache in parallel
    terminal_ids
    |> Task.async_stream(
      fn terminal_id ->
        get_terminal_with_merchant(terminal_id)
      end,
      max_concurrency: 10,
      timeout: 5000
    )
    |> Enum.count()

    Logger.info("[Cache] Warmed #{length(terminal_ids)} terminals into cache")
    :ok
  end
end
