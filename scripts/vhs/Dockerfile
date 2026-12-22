# The `vhs` recording of `docker compose up` (docker phase D5, sheet section 10). vhs 2.0.1 from
# its publisher's image plus the Docker CLI and the compose plugin from Docker's official CLI image
# (static binaries); the recording talks to the host engine through the mounted socket.
#   docker build -t aforo-l08-vhs:local scripts/vhs      (see docs/docker-phase.md D5 for the run)
FROM docker.io/library/docker:29.10.2-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439 AS cli
FROM ghcr.io/charmbracelet/vhs:v2.0.1@sha256:fa3ee7d3a83ff04336b62cb9071ba81ad6a8ef3f55942d15b3d3cc40252b961c
COPY --from=cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=cli /usr/local/libexec/docker/cli-plugins/docker-compose /usr/local/libexec/docker/cli-plugins/docker-compose
# Not root (Trivy DS-0002): run it with `--group-add 0`, the group of Docker Desktop's socket.
RUN useradd --uid 1000 --create-home rec
USER 1000
# A one-shot recorder, not a service: nothing to probe (Trivy DS-0026, wave 3).
HEALTHCHECK NONE
