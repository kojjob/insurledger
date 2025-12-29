defmodule InsurLedger.Insurance.AgentInvitations do
  @moduledoc """
  The AgentInvitations context manages the agent invitation workflow.

  Brokers invite potential agents via phone number, and invited agents
  can accept the invitation to create their agent account.

  Invitation lifecycle:
  - pending: Invitation created, awaiting acceptance
  - accepted: Invitation accepted, agent account created
  - expired: Invitation expired (passed expiration time)
  - revoked: Broker manually cancelled the invitation

  Key features:
  - Secure token-based invitation acceptance
  - Automatic expiration after configurable period
  - Resend capability with new tokens
  - Prevents duplicate pending invitations per phone/broker
  """

  import Ecto.Query
  alias InsurLedger.Repo
  alias InsurLedger.Insurance.AgentInvitation
  alias InsurLedger.Insurance.Agents

  require Logger

  # ============================================================================
  # Invitation CRUD Operations
  # ============================================================================

  @doc """
  Creates a new invitation for a broker to invite an agent.

  ## Parameters
  - broker_id: The ID of the broker sending the invitation
  - attrs: Map containing:
    - :phone (required) - Phone number in Ghana/Nigeria format
    - :first_name (required)
    - :last_name (required)
    - :commission_rate (optional, default: 15.00%)
    - :email (optional)
    - :message (optional) - Custom message from broker

  ## Returns
  - {:ok, invitation} on success
  - {:error, changeset} on validation failure
  - {:error, :existing_pending_invitation} if there's already a pending invitation
  """
  def create_invitation(broker_id, attrs) do
    attrs = Map.put(attrs, :broker_id, broker_id)

    %AgentInvitation{}
    |> AgentInvitation.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Gets an invitation by ID.

  Returns nil if not found.
  """
  def get_invitation(id) do
    Repo.get(AgentInvitation, id)
  end

  @doc """
  Gets an invitation by ID.

  Raises Ecto.NoResultsError if not found.
  """
  def get_invitation!(id) do
    Repo.get!(AgentInvitation, id)
  end

  @doc """
  Gets an invitation by its secure token.

  This is the primary method for looking up invitations during acceptance.

  ## Returns
  - {:ok, invitation} if found and token is valid
  - {:error, :not_found} if no invitation with this token
  - {:error, :expired} if invitation has expired
  - {:error, :already_used} if invitation was already accepted/revoked
  """
  def get_invitation_by_token(token) do
    case Repo.get_by(AgentInvitation, token: token) do
      nil ->
        {:error, :not_found}

      invitation ->
        cond do
          invitation.status != :pending ->
            {:error, :already_used}

          AgentInvitation.expired?(invitation) ->
            {:error, :expired}

          true ->
            {:ok, invitation}
        end
    end
  end

  @doc """
  Checks if there's an existing pending invitation for a phone number under a broker.

  ## Returns
  - {:ok, invitation} if a pending invitation exists
  - {:error, :not_found} if no pending invitation
  """
  def check_existing_invitation(broker_id, phone) do
    query =
      from i in AgentInvitation,
        where: i.broker_id == ^broker_id,
        where: i.phone == ^phone,
        where: i.status == :pending

    case Repo.one(query) do
      nil -> {:error, :not_found}
      invitation -> {:ok, invitation}
    end
  end

  # ============================================================================
  # Invitation Acceptance
  # ============================================================================

  @doc """
  Accepts an invitation and creates a new agent.

  This is a transactional operation that:
  1. Validates the invitation token
  2. Creates a new agent account
  3. Marks the invitation as accepted
  4. Links the agent to the invitation

  ## Parameters
  - token: The secure invitation token
  - user_id: The user ID for the new agent
  - additional_attrs: Optional additional agent attributes

  ## Returns
  - {:ok, %{invitation: invitation, agent: agent}} on success
  - {:error, reason} on failure
  """
  def accept_invitation(token, user_id, additional_attrs \\ %{}) do
    Repo.transaction(fn ->
      with {:ok, invitation} <- get_invitation_by_token(token),
           {:ok, agent} <- create_agent_from_invitation(invitation, user_id, additional_attrs),
           {:ok, updated_invitation} <- mark_invitation_accepted(invitation, agent.id) do
        %{invitation: updated_invitation, agent: agent}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp create_agent_from_invitation(invitation, user_id, additional_attrs) do
    agent_attrs =
      Map.merge(
        %{
          user_id: user_id,
          broker_id: invitation.broker_id,
          phone: invitation.phone,
          email: invitation.email,
          first_name: invitation.first_name,
          last_name: invitation.last_name,
          commission_rate: invitation.commission_rate
        },
        additional_attrs
      )

    Agents.create_agent(agent_attrs)
  end

  defp mark_invitation_accepted(invitation, agent_id) do
    invitation
    |> AgentInvitation.accept_changeset(agent_id)
    |> Repo.update()
  end

  # ============================================================================
  # Invitation Status Management
  # ============================================================================

  @doc """
  Marks an invitation as sent.

  Updates the sent_at timestamp.

  ## Returns
  - {:ok, invitation} on success
  - {:error, changeset} on failure
  """
  def mark_invitation_sent(%AgentInvitation{} = invitation) do
    invitation
    |> AgentInvitation.send_changeset()
    |> Repo.update()
  end

  @doc """
  Revokes an invitation.

  Only pending invitations can be revoked.

  ## Parameters
  - invitation: The invitation to revoke
  - reason: Optional reason for revocation

  ## Returns
  - {:ok, invitation} on success
  - {:error, changeset} on failure
  """
  def revoke_invitation(%AgentInvitation{} = invitation, reason \\ nil) do
    invitation
    |> AgentInvitation.revoke_changeset(reason)
    |> Repo.update()
  end

  @doc """
  Expires an invitation.

  Only pending invitations can be expired.

  ## Returns
  - {:ok, invitation} on success
  - {:error, changeset} on failure
  """
  def expire_invitation(%AgentInvitation{} = invitation) do
    invitation
    |> AgentInvitation.expire_changeset()
    |> Repo.update()
  end

  @doc """
  Resends an invitation with a new token and reset expiration.

  The resend count is incremented and limited to prevent abuse.

  ## Returns
  - {:ok, invitation} on success with new token
  - {:error, changeset} if resend limit reached or not pending
  """
  def resend_invitation(%AgentInvitation{} = invitation) do
    invitation
    |> AgentInvitation.resend_changeset()
    |> Repo.update()
  end

  # ============================================================================
  # Batch Operations
  # ============================================================================

  @doc """
  Expires all pending invitations that have passed their expiration time.

  This should be run periodically via a scheduled job.

  ## Returns
  - {:ok, count} where count is the number of expired invitations
  """
  def expire_pending_invitations do
    now = DateTime.utc_now()

    query =
      from i in AgentInvitation,
        where: i.status == :pending,
        where: i.expires_at < ^now

    {count, _} =
      Repo.update_all(query,
        set: [
          status: :expired,
          status_reason: "Invitation expired",
          updated_at: now
        ]
      )

    Logger.info("Expired #{count} pending invitations")
    {:ok, count}
  end

  # ============================================================================
  # Query Operations
  # ============================================================================

  @doc """
  Lists invitations for a broker with optional filters.

  ## Options
  - :limit - Maximum number of invitations to return (default: 100)
  - :offset - Number of records to skip (default: 0)
  - :status - Filter by status (:pending, :accepted, :expired, :revoked)
  """
  def list_invitations_for_broker(broker_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)
    status = Keyword.get(opts, :status)

    query =
      from i in AgentInvitation,
        where: i.broker_id == ^broker_id,
        order_by: [desc: i.inserted_at],
        limit: ^limit,
        offset: ^offset

    query =
      if status do
        where(query, [i], i.status == ^status)
      else
        query
      end

    Repo.all(query)
  end

  @doc """
  Counts invitations for a broker matching the given filters.

  ## Options
  - :status - Filter by status
  """
  def count_invitations_for_broker(broker_id, opts \\ []) do
    status = Keyword.get(opts, :status)

    query = from(i in AgentInvitation, where: i.broker_id == ^broker_id)

    query =
      if status do
        where(query, [i], i.status == ^status)
      else
        query
      end

    Repo.aggregate(query, :count)
  end

  @doc """
  Gets pending invitations for a broker.

  Convenience method for listing only pending invitations.
  """
  def get_pending_invitations(broker_id) do
    list_invitations_for_broker(broker_id, status: :pending)
  end

  @doc """
  Gets an invitation with preloaded associations.

  ## Options
  - :preload - List of associations to preload (default: [])

  ## Examples

      get_invitation_with_preloads(invitation_id, preload: [:broker, :agent])
  """
  def get_invitation_with_preloads(id, opts \\ []) do
    preloads = Keyword.get(opts, :preload, [])

    AgentInvitation
    |> Repo.get(id)
    |> case do
      nil -> nil
      invitation -> Repo.preload(invitation, preloads)
    end
  end

  @doc """
  Searches invitations by name, email, or phone within a broker.

  ## Parameters
  - broker_id: The broker to search within
  - search_term: The term to search for

  ## Returns
  - List of matching invitations
  """
  def search_invitations(broker_id, search_term) do
    search_pattern = "%#{search_term}%"

    from(i in AgentInvitation,
      where: i.broker_id == ^broker_id,
      where:
        ilike(i.first_name, ^search_pattern) or
          ilike(i.last_name, ^search_pattern) or
          ilike(i.email, ^search_pattern) or
          ilike(i.phone, ^search_pattern),
      order_by: [desc: i.inserted_at],
      limit: 50
    )
    |> Repo.all()
  end

  # ============================================================================
  # Statistics
  # ============================================================================

  @doc """
  Gets invitation statistics for a broker.

  ## Returns
  A map containing:
  - :total - Total number of invitations
  - :pending - Number of pending invitations
  - :accepted - Number of accepted invitations
  - :expired - Number of expired invitations
  - :revoked - Number of revoked invitations
  - :acceptance_rate - Percentage of invitations accepted
  """
  def get_invitation_stats(broker_id) do
    query =
      from i in AgentInvitation,
        where: i.broker_id == ^broker_id,
        group_by: i.status,
        select: {i.status, count(i.id)}

    stats =
      query
      |> Repo.all()
      |> Enum.into(%{})

    total = Enum.reduce(stats, 0, fn {_status, count}, acc -> acc + count end)
    accepted = Map.get(stats, :accepted, 0)

    acceptance_rate =
      if total > 0 do
        Float.round(accepted / total * 100, 2)
      else
        0.0
      end

    %{
      total: total,
      pending: Map.get(stats, :pending, 0),
      accepted: accepted,
      expired: Map.get(stats, :expired, 0),
      revoked: Map.get(stats, :revoked, 0),
      acceptance_rate: acceptance_rate
    }
  end

  @doc """
  Returns the list of valid invitation statuses.
  """
  def valid_statuses do
    AgentInvitation.valid_statuses()
  end

  @doc """
  Returns the default invitation expiration period in days.
  """
  def default_expiration_days do
    AgentInvitation.default_expiration_days()
  end

  @doc """
  Returns the maximum resend count for invitations.
  """
  def max_resend_count do
    AgentInvitation.max_resend_count()
  end
end
