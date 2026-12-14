# syntax=docker/dockerfile:1.7

# ---- Stage 1: build the admin UI once on the native builder ----
FROM --platform=$BUILDPLATFORM node:22-alpine AS ui-builder
ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0
RUN corepack enable
WORKDIR /src/ui
COPY ui/package.json ui/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY ui/ ./
RUN pnpm build

# ---- Stage 2: cross-compile the static Go binary on the native builder ----
FROM --platform=$BUILDPLATFORM golang:1.25-alpine AS go-builder
WORKDIR /src

ARG VERSION=0.0.0-dev
ARG TARGETOS
ARG TARGETARCH

COPY go.mod go.sum ./
RUN go mod download

COPY . .
# Overlay the freshly built UI so go:embed embeds up-to-date assets.
COPY --from=ui-builder /src/internal/agent/web/dist ./internal/agent/web/dist

RUN CGO_ENABLED=0 GOOS=${TARGETOS:-linux} GOARCH=${TARGETARCH} go build \
    -trimpath \
    -ldflags "-s -w -X main.version=${VERSION}" \
    -o /out/haobot-agent \
    ./cmd/haobot-agent

# ---- Stage 3: minimal runtime ----
FROM alpine:3.20
RUN apk add --no-cache ca-certificates tzdata && \
    mkdir -p /data

COPY --from=go-builder /out/haobot-agent /usr/local/bin/haobot-agent

# Hardware serial /dev/ttyUSB* access inside containers typically requires root
# or matching host dialout GID; run as root with /dev and /sys mounted.
USER root
VOLUME ["/data"]
EXPOSE 9081
ENV HAOBOT_LISTEN=0.0.0.0 \
    HAOBOT_PORT=9081 \
    HAOBOT_DATA=/data

ENTRYPOINT ["/usr/local/bin/haobot-agent"]
CMD ["serve"]
