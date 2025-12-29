# ===========================================
# SHIKA PRODUCTION DOCKERFILE
# ===========================================
# Multi-stage build for minimal production image
# Optimized for Elixir/Phoenix with OTP releases
#
# Build: docker build -t shika:latest .
# Run:   docker run -p 4000:4000 --env-file .env shika:latest

# ===========================================
# Stage 1: Build Environment
# ===========================================
ARG ELIXIR_VERSION=1.17.3
ARG OTP_VERSION=27.2
ARG DEBIAN_VERSION=bookworm-20241016-slim
ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}"
ARG RUNNER_IMAGE="debian:${DEBIAN_VERSION}"

FROM ${BUILDER_IMAGE} AS builder

# Install build dependencies
RUN apt-get update -y && apt-get install -y \
    build-essential \
    git \
    curl \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# Set build environment
ENV MIX_ENV=prod

WORKDIR /app

# Install hex and rebar
RUN mix local.hex --force && \
    mix local.rebar --force

# Copy dependency files first for better caching
COPY mix.exs mix.lock ./
COPY config config

# Fetch and compile dependencies
RUN mix deps.get --only prod && \
    mix deps.compile

# Copy application code
COPY lib lib
COPY priv priv
COPY assets assets

# Build assets
RUN mix assets.deploy

# Compile and build release
RUN mix compile && \
    mix release

# ===========================================
# Stage 2: Runtime Environment
# ===========================================
FROM ${RUNNER_IMAGE} AS runner

# Install runtime dependencies
RUN apt-get update -y && apt-get install -y \
    libstdc++6 \
    openssl \
    libncurses5 \
    locales \
    ca-certificates \
    curl \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# Set the locale
RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen
ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

# Set runtime environment
ENV MIX_ENV=prod
ENV PHX_SERVER=true
ENV PORT=4000

WORKDIR /app

# Create non-root user for security
RUN groupadd --gid 1000 shika && \
    useradd --uid 1000 --gid shika --shell /bin/bash --create-home shika

# Copy release from builder stage
COPY --from=builder --chown=shika:shika /app/_build/prod/rel/shika ./

# Switch to non-root user
USER shika

# Expose the port
EXPOSE 4000

# Health check
HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
    CMD curl -f http://localhost:4000/health || exit 1

# Start the application
CMD ["bin/shika", "start"]
