# Builds prometheus-community/smartctl_exporter from source at a pinned ref, applies the
# patches in patches/ (standby state and last-read time), and publishes the result as
# bdelima/smartctl-exporter. Upstream's own image is not used: it has neither metric.
# The scheduled workflow (.github/workflows/auto-build-publish.yml) builds the newest stable upstream release and passes
# the two build arguments below; the defaults are only for a build by hand. See README.md.

# The Go version upstream's go.mod asks for (major.minor); the workflow reads it from the release being built.
ARG GO_VERSION=1.26
FROM golang:${GO_VERSION}-bookworm AS build
WORKDIR /src
# A release tag or a full commit hash, never a branch: a build here must always match a known upstream state.
ARG SMARTCTL_EXPORTER_REF=v0.15.0
RUN git clone https://github.com/prometheus-community/smartctl_exporter.git . \
    && git checkout --detach "${SMARTCTL_EXPORTER_REF}"
COPY patches/ /patches/
# A patch that no longer applies fails the build here, loudly.
RUN git apply --check /patches/*.patch && git apply /patches/*.patch
# vet and the tests (upstream's plus the patch's) gate the image: a build that fails them produces nothing.
RUN go vet ./... && go test ./...
RUN CGO_ENABLED=0 go build -trimpath \
    -ldflags "-s -w -X github.com/prometheus/common/version.Version=${SMARTCTL_EXPORTER_REF}" \
    -o /smartctl_exporter .

# smartctl needs raw access to the drives, so this image runs as root (see docker-compose.example.yml).
FROM alpine:3
RUN apk add --no-cache smartmontools

ARG VERSION=unknown
ARG REVISION=unknown
ARG SMARTCTL_EXPORTER_REF=v0.15.0
LABEL org.opencontainers.image.source="https://github.com/bdelima/smartctl-exporter" \
      org.opencontainers.image.url="https://github.com/bdelima/smartctl-exporter" \
      org.opencontainers.image.description="prometheus-community/smartctl_exporter ${SMARTCTL_EXPORTER_REF} plus smartctl_device_standby and smartctl_device_last_read_timestamp_seconds. Not an official upstream image." \
      org.opencontainers.image.licenses="Apache-2.0 AND GPL-2.0-or-later" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${REVISION}"
ENV APP_VERSION="${VERSION}"

COPY --from=build /smartctl_exporter /bin/smartctl_exporter
EXPOSE 9633
ENTRYPOINT ["/bin/smartctl_exporter"]
