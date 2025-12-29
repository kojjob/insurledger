# Shika Payments Platform - Deployment Guide

> QR-based mobile payment platform for the Ghanaian market built with Elixir/Phoenix

## Table of Contents

- [Prerequisites](#prerequisites)
- [Local Development](#local-development)
- [Production Deployment](#production-deployment)
- [Environment Variables](#environment-variables)
- [Health Checks](#health-checks)
- [Monitoring & Observability](#monitoring--observability)
- [Troubleshooting](#troubleshooting)

---

## Prerequisites

### Required Software

- **Elixir**: 1.17.3+
- **Erlang/OTP**: 27.2+
- **PostgreSQL**: 16+
- **Docker**: 24.0+ (for containerized deployment)
- **Docker Compose**: 2.20+ (for local development)

### Generate Secrets

Before deployment, generate all required secrets:

```bash
# Generate Phoenix secret key base
mix phx.gen.secret

# Generate Guardian JWT secret
mix guardian.gen.secret

# Generate 64-byte secrets for QR signing
mix phx.gen.secret 64  # For QR_SIGNING_SECRET
mix phx.gen.secret 64  # For P2P_QR_SIGNING_SECRET

# Generate webhook signing secret
mix phx.gen.secret 64  # For WEBHOOK_SIGNING_SECRET
```

---

## Local Development

### Option 1: Docker Compose (Recommended)

The easiest way to run the application locally:

```bash
# 1. Clone the repository
git clone <repository-url>
cd shika

# 2. Copy environment file
cp .env.example .env

# 3. Edit .env and add your secrets
# (At minimum, set SECRET_KEY_BASE, GUARDIAN_SECRET_KEY,
#  QR_SIGNING_SECRET, and P2P_QR_SIGNING_SECRET)

# 4. Start services
docker compose up -d

# 5. View logs
docker compose logs -f app

# 6. Access the application
open http://localhost:4000

# 7. Access remote console (for debugging)
docker compose exec app bin/shika remote
```

### Option 2: Native Development

For development without Docker:

```bash
# 1. Install dependencies
mix deps.get

# 2. Create and configure database
mix ecto.create
mix ecto.migrate

# 3. Start Phoenix server
mix phx.server

# Or start with interactive console
iex -S mix phx.server
```

### Running Tests

```bash
# Run all tests
mix test

# Run with coverage
mix test --cover

# Run specific test file
mix test test/shika/webhooks/webhook_delivery_test.exs

# Run tests in watch mode (requires mix_test_watch)
mix test.watch
```

---

## Production Deployment

### Option 1: Docker Deployment

#### Build Production Image

```bash
# Build the Docker image
docker build -t shika:latest .

# Tag for your registry
docker tag shika:latest your-registry.com/shika:v1.0.0

# Push to registry
docker push your-registry.com/shika:v1.0.0
```

#### Run with Docker Compose

```bash
# Create production environment file
cp .env.example .env.prod

# Edit .env.prod with production values
# IMPORTANT: Use strong, unique secrets for production!

# Start with production overrides
docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d

# Scale to multiple replicas
docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --scale app=3
```

### Option 2: Fly.io Deployment

Shika is optimized for Fly.io deployment in the Ghana region (`acc`):

```bash
# Install Fly CLI
curl -L https://fly.io/install.sh | sh

# Login to Fly.io
fly auth login

# Launch application (first time)
fly launch --region acc

# Set secrets
fly secrets set \
  SECRET_KEY_BASE="$(mix phx.gen.secret)" \
  GUARDIAN_SECRET_KEY="$(mix guardian.gen.secret)" \
  QR_SIGNING_SECRET="$(mix phx.gen.secret 64)" \
  P2P_QR_SIGNING_SECRET="$(mix phx.gen.secret 64)" \
  WEBHOOK_SIGNING_SECRET="$(mix phx.gen.secret 64)"

# Deploy
fly deploy

# View logs
fly logs

# SSH into instance
fly ssh console
```

### Option 3: Kubernetes Deployment

Example Kubernetes manifests:

```yaml
# deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: shika
  labels:
    app: shika
spec:
  replicas: 3
  selector:
    matchLabels:
      app: shika
  template:
    metadata:
      labels:
        app: shika
    spec:
      containers:
        - name: shika
          image: your-registry.com/shika:v1.0.0
          ports:
            - containerPort: 4000
          envFrom:
            - secretRef:
                name: shika-secrets
            - configMapRef:
                name: shika-config
          livenessProbe:
            httpGet:
              path: /health
              port: 4000
            initialDelaySeconds: 30
            periodSeconds: 10
          readinessProbe:
            httpGet:
              path: /health/ready
              port: 4000
            initialDelaySeconds: 5
            periodSeconds: 5
          resources:
            requests:
              memory: "256Mi"
              cpu: "250m"
            limits:
              memory: "1Gi"
              cpu: "1000m"
---
# service.yaml
apiVersion: v1
kind: Service
metadata:
  name: shika
spec:
  selector:
    app: shika
  ports:
    - port: 80
      targetPort: 4000
  type: ClusterIP
---
# configmap.yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: shika-config
data:
  PHX_HOST: "api.shika.example.com"
  PORT: "4000"
  POOL_SIZE: "20"
  LOG_LEVEL: "info"
  DATABASE_SSL: "true"
```

### Database Migrations

Always run migrations before starting new deployments:

```bash
# Docker
docker compose exec app bin/shika eval "Shika.Release.migrate()"

# Fly.io
fly ssh console -C "/app/bin/shika eval 'Shika.Release.migrate()'"

# Kubernetes
kubectl exec -it deployment/shika -- /app/bin/shika eval "Shika.Release.migrate()"
```

---

## Environment Variables

### Required Variables

| Variable | Description | Example |
|----------|-------------|---------|
| `DATABASE_URL` | PostgreSQL connection string | `ecto://user:pass@host/shika_prod` |
| `SECRET_KEY_BASE` | Phoenix secret key (64+ chars) | Generate with `mix phx.gen.secret` |
| `GUARDIAN_SECRET_KEY` | JWT signing secret | Generate with `mix guardian.gen.secret` |
| `QR_SIGNING_SECRET` | HMAC secret for QR codes | Generate with `mix phx.gen.secret 64` |
| `P2P_QR_SIGNING_SECRET` | HMAC secret for P2P QR codes | Generate with `mix phx.gen.secret 64` |
| `PHX_HOST` | Production hostname | `api.shika.example.com` |

### Optional Variables

| Variable | Description | Default |
|----------|-------------|---------|
| `PORT` | HTTP port | `4000` |
| `POOL_SIZE` | Database connection pool | `10` |
| `POOL_COUNT` | Number of connection pools | `1` |
| `DATABASE_SSL` | Enable SSL for database | `false` |
| `ECTO_IPV6` | Enable IPv6 for database | `false` |
| `LOG_LEVEL` | Logging level | `info` |
| `GUARDIAN_TOKEN_TTL` | JWT expiry in seconds | `3600` |
| `QR_EXPIRY_SECONDS` | Dynamic QR expiry | `300` |

### Rate Limiting

| Variable | Description | Default |
|----------|-------------|---------|
| `RATE_LIMIT_PER_MINUTE` | API requests per IP/minute | `60` |
| `PAYMENT_ATTEMPTS_PER_HOUR` | Payment attempts per user/hour | `20` |

### Transaction Limits (in pesewas)

| Variable | Description | Default |
|----------|-------------|---------|
| `MAX_TRANSACTION_AMOUNT` | Max single transaction | `1000000` (10,000 GHS) |
| `MAX_DAILY_AMOUNT` | Max daily total per user | `5000000` (50,000 GHS) |
| `MAX_DAILY_TRANSACTIONS` | Max transactions per day | `50` |

### Security

| Variable | Description | Default |
|----------|-------------|---------|
| `PIN_LOCKOUT_ATTEMPTS` | Failed PINs before lockout | `5` |
| `PIN_LOCKOUT_DURATION` | Lockout duration in seconds | `1800` (30 min) |
| `DEVICE_TRUST_THRESHOLD` | OTP required above (pesewas) | `50000` (500 GHS) |

### Background Jobs (Oban)

| Variable | Description | Default |
|----------|-------------|---------|
| `OBAN_WEBHOOK_CONCURRENCY` | Webhook delivery workers | `5` |
| `OBAN_RECONCILIATION_CONCURRENCY` | Reconciliation workers | `2` |

### Webhooks

| Variable | Description | Default |
|----------|-------------|---------|
| `WEBHOOK_SIGNING_SECRET` | HMAC secret for webhook signatures | Required |
| `WEBHOOK_TIMEOUT_MS` | Delivery timeout | `5000` |
| `WEBHOOK_MAX_RETRIES` | Maximum retry attempts | `5` |

---

## Health Checks

The application exposes health check endpoints for monitoring and orchestration:

### Endpoints

| Endpoint | Purpose | Response |
|----------|---------|----------|
| `GET /health` | Basic liveness probe | `{"status": "ok"}` |
| `GET /health/ready` | Readiness probe (includes DB) | `{"status": "ok", "checks": {...}}` |
| `GET /health/detailed` | Detailed system status | Full system information |

### Usage Examples

```bash
# Basic health check
curl http://localhost:4000/health
# {"status":"ok","timestamp":"2024-01-15T10:30:00Z"}

# Readiness check (for load balancers)
curl http://localhost:4000/health/ready
# {"status":"ok","checks":{"database":"connected"}}

# Detailed status (for monitoring dashboards)
curl http://localhost:4000/health/detailed
# {"status":"ok","checks":{"database":"connected","oban":"running"},...}
```

### Kubernetes Probe Configuration

```yaml
livenessProbe:
  httpGet:
    path: /health
    port: 4000
  initialDelaySeconds: 30
  periodSeconds: 10
  failureThreshold: 3

readinessProbe:
  httpGet:
    path: /health/ready
    port: 4000
  initialDelaySeconds: 5
  periodSeconds: 5
  failureThreshold: 3
```

---

## Monitoring & Observability

### Logging

Logs are output in JSON format for easy parsing:

```bash
# View logs with Docker
docker compose logs -f app

# Filter by level
docker compose logs -f app 2>&1 | grep '"level":"error"'

# Fly.io logs
fly logs --app shika
```

### Metrics (Prometheus)

When `PROMETHEUS_ENABLED=true`, metrics are exposed at `/metrics`:

```bash
curl http://localhost:4000/metrics
```

Key metrics:
- `phoenix_http_request_duration_seconds` - Request latency
- `ecto_query_duration_seconds` - Database query time
- `oban_job_duration_seconds` - Background job duration
- `shika_transactions_total` - Transaction count by status
- `shika_qr_codes_generated_total` - QR code generation count

### Error Tracking (Sentry)

Configure Sentry for error tracking:

```bash
# Set the Sentry DSN
export SENTRY_DSN="https://key@sentry.io/project"
```

---

## Troubleshooting

### Common Issues

#### Database Connection Failed

```
** (DBConnection.ConnectionError) tcp connect: connection refused
```

**Solution**: Ensure PostgreSQL is running and DATABASE_URL is correct:

```bash
# Check database connectivity
docker compose exec db pg_isready -U postgres

# Verify environment variable
echo $DATABASE_URL
```

#### Secret Key Base Missing

```
** (ArgumentError) secret key base is required
```

**Solution**: Generate and set SECRET_KEY_BASE:

```bash
export SECRET_KEY_BASE=$(mix phx.gen.secret)
```

#### Health Check Failing

```bash
# Check application logs
docker compose logs app --tail=100

# Verify health endpoint manually
curl -v http://localhost:4000/health
```

#### Migrations Not Running

```bash
# Run migrations manually
docker compose exec app bin/shika eval "Shika.Release.migrate()"

# Check migration status
docker compose exec app bin/shika eval "Ecto.Migrator.migrations(Shika.Repo)"
```

### Debug Mode

For debugging production issues:

```bash
# Connect to remote console
docker compose exec app bin/shika remote

# Or with Fly.io
fly ssh console -C "/app/bin/shika remote"

# Then in IEx:
iex> Shika.Repo.all(Shika.Accounts.User) |> length()
iex> :observer.start()  # Opens observer GUI (needs X11)
```

### Performance Issues

Check database query performance:

```elixir
# In IEx console
iex> Ecto.Adapters.SQL.explain(Shika.Repo, :all, from(u in User))
```

Check connection pool status:

```elixir
iex> :sys.get_state(Shika.Repo) |> Map.get(:pool_size)
```

---

## Security Checklist

Before going to production, verify:

- [ ] All secrets are generated with cryptographically secure methods
- [ ] DATABASE_URL uses SSL (`?ssl=true` or `DATABASE_SSL=true`)
- [ ] PHX_HOST matches your actual domain
- [ ] Rate limiting is configured appropriately
- [ ] Transaction limits are set for your market
- [ ] Webhook endpoints are verified with signatures
- [ ] HTTPS is enforced at the load balancer level
- [ ] Sentry or error tracking is configured
- [ ] Database backups are scheduled
- [ ] Log retention policy is in place

---

## Support

For issues or questions:

- GitHub Issues: [repository-url]/issues
- Documentation: [docs-url]
- Email: support@shika.com

---

*Last updated: December 2024*
