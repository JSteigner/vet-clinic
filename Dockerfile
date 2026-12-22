# The production image: Phoenix serving the GraphQL API and the built React
# app. Built from the repo root, since it needs both folders; fly.toml points
# here. Follows `mix phx.gen.release --docker`, plus a frontend stage.
#
#   - https://hub.docker.com/r/hexpm/elixir/tags - for the Elixir builder image
#   - https://hub.docker.com/_/debian/tags?name=trixie-20261027-slim - for the runner image
#   - https://hub.docker.com/_/node/tags - for the frontend builder image
#
# Keep the versions in step with .tool-versions. The three stages use the same
# Debian release.

ARG ELIXIR_VERSION=1.20.4
ARG OTP_VERSION=29.1.2
ARG DEBIAN_VERSION=trixie-20261027-slim
ARG NODE_VERSION=26.15.1

ARG BUILDER_IMAGE="docker.io/hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}"
ARG RUNNER_IMAGE="docker.io/debian:${DEBIAN_VERSION}"
ARG FRONTEND_IMAGE="docker.io/node:${NODE_VERSION}-trixie-slim"

# 1. The React app. `npm run build` type-checks it (tests and e2e specs
# included) and writes dist/. VITE_API_URL is left unset, so the app calls
# the API on its own origin.
FROM ${FRONTEND_IMAGE} AS frontend

WORKDIR /app/frontend

COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci

COPY frontend/ ./
RUN npm run build

# 2. The Elixir release, with the React build in priv/static.
FROM ${BUILDER_IMAGE} AS builder

# install build dependencies
RUN apt-get update \
  && apt-get install -y --no-install-recommends build-essential git \
  && rm -rf /var/lib/apt/lists/*

# prepare build dir
WORKDIR /app

# install hex + rebar
RUN mix local.hex --force \
  && mix local.rebar --force

# set build ENV
ENV MIX_ENV="prod"

# install mix dependencies
COPY backend/mix.exs backend/mix.lock ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config

# copy compile-time config files before we compile dependencies
# to ensure any relevant config change will trigger the dependencies
# to be re-compiled.
COPY backend/config/config.exs backend/config/${MIX_ENV}.exs config/
RUN mix deps.compile

COPY backend/priv priv

COPY backend/lib lib

# Compile the release
RUN mix compile

# The built React app, served by VetClinicWeb.SpaController and Plug.Static
COPY --from=frontend /app/frontend/dist/ priv/static/

# Changes to config/runtime.exs don't require recompiling the code
COPY backend/config/runtime.exs config/

COPY backend/rel rel
RUN mix release

# 3. The runner: only the compiled release and what it needs at runtime.
FROM ${RUNNER_IMAGE} AS final

RUN apt-get update \
  && apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales ca-certificates \
  && rm -rf /var/lib/apt/lists/*

# Set the locale
RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen \
  && locale-gen

ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

WORKDIR "/app"
RUN chown nobody /app

# set runner ENV
ENV MIX_ENV="prod"

# Only copy the final release from the build stage
COPY --from=builder --chown=nobody:root /app/_build/${MIX_ENV}/rel/vet_clinic ./

USER nobody

CMD ["/app/bin/server"]
