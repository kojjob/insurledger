defmodule InsurLedger.Audit do
  @moduledoc """
  Audit logging context for sensitive operations.

  Provides functions to record and query audit logs.

  ## Usage

      # Log a successful payment initiation
      Audit.log(:user, user.id, "payment.initiated", "payment", payment.id,
        result: :success,
        metadata: %{amount: 5000, currency: "GHS"},
        ip: "192.168.1.1"
      )

      # Log a blocked action
      Audit.log(:system, nil, "user.login", "user", user.id,
        result: :blocked,
        failure_reason: "IP blocklisted",
        risk_flags: ["suspicious_ip", "new_device"]
      )
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Audit.Log

  @type actor_type :: :user | :system | :admin | :api
  @type result :: :success | :failure | :blocked

  @doc """
  Records an audit log entry.

  ## Required Arguments

  - `actor_type` - :user, :system, :admin, or :api
  - `actor_id` - The ID of the actor (can be nil for system actions)
  - `action` - The action in dot notation (e.g., "payment.initiated")
  - `resource_type` - The type of resource affected
  - `resource_id` - The ID of the resource (can be nil)

  ## Options

  - `:result` - :success, :failure, or :blocked (required)
  - `:failure_reason` - Reason for failure/block (required if not success)
  - `:metadata` - Map of additional context
  - `:ip` - Actor's IP address
  - `:device_fingerprint` - Device identifier
  - `:session_id` - Session identifier
  - `:risk_score` - Risk score at time of action
  - `:risk_flags` - List of risk flags triggered

  ## Examples

      iex> Audit.log(:user, user_id, "payment.initiated", "payment", payment_id,
      ...>   result: :success,
      ...>   metadata: %{amount: 5000}
      ...> )
      {:ok, %Log{}}

      iex> Audit.log(:system, nil, "user.blocked", "user", user_id,
      ...>   result: :blocked,
      ...>   failure_reason: "Velocity limit exceeded"
      ...> )
      {:ok, %Log{}}
  """
  @spec log(actor_type(), binary() | nil, String.t(), String.t(), binary() | nil, keyword()) ::
          {:ok, Log.t()} | {:error, Ecto.Changeset.t()}
  def log(actor_type, actor_id, action, resource_type, resource_id, opts \\ []) do
    result = Keyword.fetch!(opts, :result)

    attrs = %{
      actor_type: to_string(actor_type),
      actor_id: actor_id,
      action: action,
      resource_type: resource_type,
      resource_id: resource_id,
      result: to_string(result),
      failure_reason: Keyword.get(opts, :failure_reason),
      metadata: Keyword.get(opts, :metadata, %{}),
      actor_ip: Keyword.get(opts, :ip),
      device_fingerprint: Keyword.get(opts, :device_fingerprint),
      session_id: Keyword.get(opts, :session_id),
      risk_score: Keyword.get(opts, :risk_score),
      risk_flags: Keyword.get(opts, :risk_flags, [])
    }

    %Log{}
    |> Log.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Records a successful action. Convenience wrapper around `log/6`.
  """
  def log_success(actor_type, actor_id, action, resource_type, resource_id, opts \\ []) do
    opts = Keyword.put(opts, :result, :success)
    log(actor_type, actor_id, action, resource_type, resource_id, opts)
  end

  @doc """
  Records a failed action. Convenience wrapper around `log/6`.
  """
  def log_failure(actor_type, actor_id, action, resource_type, resource_id, reason, opts \\ []) do
    opts =
      opts
      |> Keyword.put(:result, :failure)
      |> Keyword.put(:failure_reason, reason)

    log(actor_type, actor_id, action, resource_type, resource_id, opts)
  end

  @doc """
  Records a blocked action. Convenience wrapper around `log/6`.
  """
  def log_blocked(actor_type, actor_id, action, resource_type, resource_id, reason, opts \\ []) do
    opts =
      opts
      |> Keyword.put(:result, :blocked)
      |> Keyword.put(:failure_reason, reason)

    log(actor_type, actor_id, action, resource_type, resource_id, opts)
  end

  # Query functions

  @doc """
  Gets audit logs for a specific actor.

  ## Options

  - `:limit` - Maximum number of logs to return (default: 50)
  - `:since` - Only return logs after this datetime
  - `:action` - Filter by action prefix (e.g., "payment")
  """
  @spec get_actor_logs(actor_type(), binary(), keyword()) :: [Log.t()]
  def get_actor_logs(actor_type, actor_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    since = Keyword.get(opts, :since)
    action_prefix = Keyword.get(opts, :action)

    query =
      from l in Log,
        where: l.actor_type == ^to_string(actor_type) and l.actor_id == ^actor_id,
        order_by: [desc: l.inserted_at],
        limit: ^limit

    query = if since, do: where(query, [l], l.inserted_at > ^since), else: query

    query =
      if action_prefix do
        prefix = "#{action_prefix}.%"
        where(query, [l], like(l.action, ^prefix))
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Gets audit logs for a specific resource.
  """
  @spec get_resource_logs(String.t(), binary(), keyword()) :: [Log.t()]
  def get_resource_logs(resource_type, resource_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    from(l in Log,
      where: l.resource_type == ^resource_type and l.resource_id == ^resource_id,
      order_by: [desc: l.inserted_at],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc """
  Gets recent blocked or failed actions for an actor.
  Useful for detecting abuse patterns.
  """
  @spec get_recent_failures(actor_type(), binary(), keyword()) :: [Log.t()]
  def get_recent_failures(actor_type, actor_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.utc_now() |> DateTime.add(-hours * 3600, :second)

    from(l in Log,
      where:
        l.actor_type == ^to_string(actor_type) and
          l.actor_id == ^actor_id and
          l.result in ["failure", "blocked"] and
          l.inserted_at > ^since,
      order_by: [desc: l.inserted_at],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc """
  Counts actions by result type for an actor within a time window.

  ## Example

      iex> Audit.count_by_result(:user, user_id, hours: 24)
      %{"success" => 45, "failure" => 3, "blocked" => 1}
  """
  @spec count_by_result(actor_type(), binary(), keyword()) :: map()
  def count_by_result(actor_type, actor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.utc_now() |> DateTime.add(-hours * 3600, :second)

    from(l in Log,
      where:
        l.actor_type == ^to_string(actor_type) and
          l.actor_id == ^actor_id and
          l.inserted_at > ^since,
      group_by: l.result,
      select: {l.result, count(l.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Gets logs with specific risk flags.
  """
  @spec get_flagged_logs(list(String.t()), keyword()) :: [Log.t()]
  def get_flagged_logs(flags, opts \\ []) when is_list(flags) do
    limit = Keyword.get(opts, :limit, 50)
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.utc_now() |> DateTime.add(-hours * 3600, :second)

    from(l in Log,
      where: l.inserted_at > ^since and fragment("? && ?", l.risk_flags, ^flags),
      order_by: [desc: l.inserted_at],
      limit: ^limit
    )
    |> Repo.all()
  end

  @doc """
  Gets a summary of actions over time for analytics.
  """
  @spec daily_summary(Date.t(), keyword()) :: map()
  def daily_summary(date, opts \\ []) do
    action_prefix = Keyword.get(opts, :action)

    start_of_day = DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
    end_of_day = DateTime.new!(Date.add(date, 1), ~T[00:00:00], "Etc/UTC")

    query =
      from l in Log,
        where: l.inserted_at >= ^start_of_day and l.inserted_at < ^end_of_day,
        group_by: [l.action, l.result],
        select: {l.action, l.result, count(l.id)}

    query =
      if action_prefix do
        prefix = "#{action_prefix}.%"
        where(query, [l], like(l.action, ^prefix))
      else
        query
      end

    query
    |> Repo.all()
    |> Enum.reduce(%{}, fn {action, result, count}, acc ->
      Map.update(acc, action, %{result => count}, fn existing ->
        Map.put(existing, result, count)
      end)
    end)
  end
end
