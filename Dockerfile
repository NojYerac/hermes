# Build-time version pins — override with --build-arg as needed.
ARG GO_VERSION=1.27.4
ARG GINKGO_VERSION=latest
ARG GOLANGCI_LINT_VERSION=latest
ARG PROTOC_GEN_GO_VERSION=latest
ARG PROTOC_GEN_GO_GRPC_VERSION=latest
ARG MOCKERY_VERSION=latest

# ─── Stage 1: build hermes-bridge ────────────────────────────────────────────
FROM golang:${GO_VERSION}-alpine AS builder

RUN apk add --no-cache build-base git

WORKDIR /src

# Cache module downloads before copying the rest of the source.
COPY go.mod go.sum* ./
RUN go mod download

COPY . .

RUN CGO_ENABLED=0 go build -ldflags="-s -w" -o /hermes-bridge ./cmd/hermes-bridge

# ─── Stage 2: runtime image ──────────────────────────────────────────────────
# Re-declare ARGs so they are in scope for this stage.
ARG GO_VERSION
ARG GINKGO_VERSION
ARG GOLANGCI_LINT_VERSION
ARG PROTOC_GEN_GO_VERSION
ARG PROTOC_GEN_GO_GRPC_VERSION
ARG MOCKERY_VERSION

# System deps required for module fetching and CGO-optional builds.
# protobuf-dev provides the protoc compiler and well-known proto includes.
RUN apk add --no-cache build-base git openssh ca-certificates curl protobuf protobuf-dev

# Ginkgo BDD test runner.
RUN go install github.com/onsi/ginkgo/v2/ginkgo@${GINKGO_VERSION}

# GolangCI-Lint via the official binary distribution script.
RUN curl -sSfL https://golangci-lint.run/install.sh \
    | sh -s -- -b /go/bin ${GOLANGCI_LINT_VERSION}

# Protobuf / gRPC code-generation plugins.
RUN go install google.golang.org/protobuf/cmd/protoc-gen-go@${PROTOC_GEN_GO_VERSION} \
    && go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@${PROTOC_GEN_GO_GRPC_VERSION}

# Mock generation.
RUN go install github.com/vektra/mockery/v2@${MOCKERY_VERSION}

FROM golang:${GO_VERSION}-alpine

# Propagate build args into the stage environment for use in RUN commands.
ARG GINKGO_VERSION
ARG GOLANGCI_LINT_VERSION
ARG PROTOC_GEN_GO_VERSION
ARG PROTOC_GEN_GO_GRPC_VERSION
ARG MOCKERY_VERSION

RUN apk add --no-cache gcc

# Copy the compiled bridge binary from the builder stage.
COPY --from=builder /hermes-bridge /go/bin/hermes-bridge
# Copy the installed tools from the builder stage.
COPY --from=builder \
    /go/bin/ginkgo \
    /go/bin/golangci-lint \
    /go/bin/protoc-gen-go \
    /go/bin/protoc-gen-go-grpc \
    /go/bin/mockery \
    /go/bin/

# Create a non-root user and pre-create the Go cache directories so they are
# owned by that user before the volume mounts are applied at runtime.
RUN addgroup -g 1000 -S hermes && adduser -u 1000 -S -G hermes hermes \
    && mkdir -p /go/pkg /.cache/go-build \
    && chown -R hermes:hermes /go/pkg /.cache/go-build

USER hermes

# Bind address can be overridden at runtime; defaults to 127.0.0.1:3010.
ENV HERMES_ADDR=127.0.0.1:3010
# Comma-separated list of executable names the bridge may run.
# Defaults to go,ginkgo,golangci-lint when unset.
ENV HERMES_ALLOWED_COMMANDS=

EXPOSE 3010

ENTRYPOINT ["/go/bin/hermes-bridge"]
