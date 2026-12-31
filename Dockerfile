# Find eligible builder and runner images on Docker Hub. We use Ubuntu/Debian instead of
# Alpine to avoid DNS resolution issues in production.
#
# https://hub.docker.com/r/hexpm/elixir/tags?page=1&name=ubuntu
# https://hub.docker.com/_/ubuntu?tab=tags
#
#
# This file is based on these images:
#
#   - https://hub.docker.com/r/hexpm/elixir/tags - for the build image
#   - https://hub.docker.com/_/debian?tab=tags&page=1&name=trixie-20261218-slim - for the release image
#   - https://pkgs.org/ - resource for finding needed packages
#   - Ex: hexpm/elixir:1.20.5-erlang-29.2.1-debian-trixie-20261218-slim
#
# Use Trixie or newer in both stages for OpenSSL 3.5 and OTP's hybrid TLS support.
# The precompiled mdex_native NIF also requires glibc 2.33 or newer.
ARG ELIXIR_VERSION=1.20.5
ARG OTP_VERSION=29.2.1
ARG BUILDER_DEBIAN_VERSION=trixie-20261218-slim
ARG RUNNER_DEBIAN_VERSION=trixie-20261218-slim

ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${BUILDER_DEBIAN_VERSION}"
ARG RUNNER_IMAGE="debian:${RUNNER_DEBIAN_VERSION}"

FROM ${BUILDER_IMAGE} as builder

ARG revision
ENV APP_REVISION=$revision
RUN echo $revision > APP_REVISION

# install build dependencies
RUN apt-get update -y && apt-get install -y build-essential git curl \
  && apt-get clean && rm -f /var/lib/apt/lists/*_*

# Install Node.js and npm
RUN curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
  && apt-get -y install nodejs

# prepare build dir
WORKDIR /app

# install hex + rebar
RUN mix local.hex --force && \
  mix local.rebar --force

# set build ENV
ENV MIX_ENV="prod"

# install mix dependencies
COPY mix.exs mix.lock ./

ENV NOTESCLUB_IS_OBAN_PRO_ENABLED="true"

RUN --mount=type=secret,id=OBAN_KEY_FINGERPRINT \
  --mount=type=secret,id=OBAN_LICENSE_KEY \
  mix hex.repo add oban https://repo.oban.pro \
  --fetch-public-key "$(cat /run/secrets/OBAN_KEY_FINGERPRINT)" \
  --auth-key "$(cat /run/secrets/OBAN_LICENSE_KEY)" && \
  mix deps.get --only "$MIX_ENV" && \
  mix hex.repo remove oban

RUN mkdir config

# copy compile-time config files before we compile dependencies
# to ensure any relevant config change will trigger the dependencies
# to be re-compiled.
COPY config/config.exs config/${MIX_ENV}.exs config/

RUN mix do deps.compile, tailwind.install --if-missing, esbuild.install --if-missing

COPY priv priv

COPY lib lib

COPY assets assets

RUN npm install --prefix assets

# compile assets
RUN mix assets.deploy

# Compile the release
RUN mix compile

# Changes to config/runtime.exs don't require recompiling the code
COPY config/runtime.exs config/

COPY rel rel
RUN mix release

# start a new build stage so that the final image will only contain
# the compiled release and other runtime necessities
FROM ${RUNNER_IMAGE}

RUN apt-get update -y && apt-get install -y libstdc++6 openssl libncurses6 locales ca-certificates \
  && apt-get clean && rm -f /var/lib/apt/lists/*_*

# Set the locale
RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen

ENV LANG en_US.UTF-8
ENV LANGUAGE en_US:en
ENV LC_ALL en_US.UTF-8

WORKDIR "/app"
RUN chown nobody /app

# set runner ENV
ENV MIX_ENV="prod"

# Only copy the final release from the build stage
COPY --from=builder --chown=nobody:root /app/_build/${MIX_ENV}/rel/notesclub ./

USER nobody

CMD ["sh", "-c", "/app/bin/notesclub eval Notesclub.Release.migrate && exec /app/bin/server"]
