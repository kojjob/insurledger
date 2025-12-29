defmodule InsurLedgerWeb.HealthController do
  @moduledoc """
  Health check endpoints for load balancers and monitoring systems.

  ## Endpoints

  - `GET /health` - Basic liveness check (returns 200 if app is running)
  - `GET /health/ready` - Readiness check (verifies database and Oban connections)
  - `GET /health/detailed` - Detailed system status (for monitoring dashboards)

  ## Response Codes

  - `200 OK` - Service is healthy
  - `503 Service Unavailable` - Service is unhealthy (fail the health check)

  ## Security Note

  The `/health/detailed` endpoint exposes internal metrics. In production,
  consider placing it behind authentication or restricting access by IP.
  """
  use InsurLedgerWeb, :controller

  alias InsurLedger.Repo

  @doc """
  Basic liveness probe - returns 200 if the application is running.

  This endpoint should always return 200 unless the application has crashed.
  Used by Kubernetes liveness probes and basic load balancer health checks.
  """
  def index(conn, _params) do
    json(conn, %{
      status: "ok",
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
    })
  end

  @doc """
  Readiness probe - verifies all dependencies are connected.

  Checks:
  - Database connection (PostgreSQL)
  - Oban job queue status

  Returns 503 if any dependency is unavailable, signaling the load balancer
  to temporarily remove this instance from the pool.
  """
  def ready(conn, _params) do
    checks = %{
      database: check_database(),
      oban: check_oban()
    }

    all_healthy = Enum.all?(checks, fn {_, status} -> status == :ok end)

    status_code = if all_healthy, do: 200, else: 503
    status_text = if all_healthy, do: "ready", else: "not_ready"

    conn
    |> put_status(status_code)
    |> json(%{
      status: status_text,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      checks: format_checks(checks)
    })
  end

  @doc """
  Detailed health status with system metrics.

  Includes:
  - Memory usage
  - Process count
  - Database connection pool stats
  - Oban queue depths
  - Application version

  Note: This endpoint may expose sensitive operational details.
  Consider authentication for production use.
  """
  def detailed(conn, _params) do
    checks = %{
      database: check_database(),
      oban: check_oban()
    }

    all_healthy = Enum.all?(checks, fn {_, status} -> status == :ok end)
    status_code = if all_healthy, do: 200, else: 503

    conn
    |> put_status(status_code)
    |> json(%{
      status: if(all_healthy, do: "healthy", else: "degraded"),
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      version: get_app_version(),
      checks: format_checks(checks),
      system: get_system_metrics(),
      database: get_database_metrics(),
      oban: get_oban_metrics()
    })
  end

  # ===========================================
  # Health Check Functions
  # ===========================================

  defp check_database do
    case Repo.query("SELECT 1", [], timeout: 5000) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, inspect(reason)}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp check_oban do
    # Check if Oban is running by checking its supervisor
    case Process.whereis(Oban) do
      nil -> {:error, "Oban not running"}
      _pid -> :ok
    end
  end

  # ===========================================
  # Metrics Collection
  # ===========================================

  defp get_app_version do
    case :application.get_key(:insurledger, :vsn) do
      {:ok, version} -> to_string(version)
      _ -> "unknown"
    end
  end

  defp get_system_metrics do
    memory = :erlang.memory()

    %{
      memory: %{
        total_mb: div(memory[:total], 1_048_576),
        processes_mb: div(memory[:processes], 1_048_576),
        ets_mb: div(memory[:ets], 1_048_576),
        binary_mb: div(memory[:binary], 1_048_576)
      },
      processes: %{
        count: :erlang.system_info(:process_count),
        limit: :erlang.system_info(:process_limit)
      },
      schedulers: %{
        online: :erlang.system_info(:schedulers_online),
        total: :erlang.system_info(:schedulers)
      },
      uptime_seconds: get_uptime()
    }
  end

  defp get_uptime do
    {uptime, _} = :erlang.statistics(:wall_clock)
    div(uptime, 1000)
  end

  defp get_database_metrics do
    # Get Ecto pool stats if available
    case DBConnection.get_connection_metrics(Repo) do
      {:ok, metrics} ->
        %{
          pool_size: metrics[:pool_size] || 0,
          checked_out: metrics[:checked_out] || 0,
          queued: metrics[:queued] || 0
        }

      _ ->
        %{
          pool_size: get_pool_size(),
          checked_out: "unavailable",
          queued: "unavailable"
        }
    end
  rescue
    _ ->
      %{
        pool_size: get_pool_size(),
        checked_out: "unavailable",
        queued: "unavailable"
      }
  end

  defp get_pool_size do
    Application.get_env(:insurledger, InsurLedger.Repo)[:pool_size] || 10
  end

  defp get_oban_metrics do
    # Get Oban queue configuration
    queues = Application.get_env(:insurledger, Oban)[:queues] || []

    %{
      queues:
        Enum.into(queues, %{}, fn {queue, limit} ->
          {queue, %{limit: limit, available: get_queue_available(queue)}}
        end)
    }
  end

  defp get_queue_available(queue_name) do
    # Try to get queue stats - this is best-effort
    try do
      import Ecto.Query

      pending_count =
        Oban.Job
        |> where([j], j.queue == ^to_string(queue_name))
        |> where([j], j.state in ["available", "scheduled"])
        |> Repo.aggregate(:count, :id)

      pending_count
    rescue
      _ -> "unavailable"
    end
  end

  defp format_checks(checks) do
    Enum.into(checks, %{}, fn
      {name, :ok} -> {name, %{status: "healthy"}}
      {name, {:error, reason}} -> {name, %{status: "unhealthy", error: reason}}
    end)
  end
end
