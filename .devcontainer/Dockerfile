# Dev container (docker phase D5, sheet section 10): Ruby 4.0.10 with the native build tools the
# Gemfile needs, on the same pinned base as the runtime image (no second Ruby image to pull).
FROM docker.io/library/ruby:4.0.10-slim@sha256:eaecebca63205af55a09292294e4d2421c20b07ae5ee7192ae6a9c3f7aff07f5

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libyaml-dev pkg-config python3 && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives && \
    groupadd --gid 1000 dev && useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash dev && \
    mkdir -p /usr/local/bundle /usr/local/bundle-config && chown -R dev:dev /usr/local/bundle /usr/local/bundle-config

# Gems live in the image's bundle path, not in the checkout's vendor/bundle (which may hold another
# platform's gems): BUNDLE_APP_CONFIG hides the checkout's .bundle/config.
ENV BUNDLE_PATH=/usr/local/bundle BUNDLE_APP_CONFIG=/usr/local/bundle-config
USER dev
# A development tool, not a service: nothing to probe (Trivy DS-0026, wave 3).
HEALTHCHECK NONE
