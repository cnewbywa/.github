# Static Go binary. Context: the module root. Build argument: PACKAGE (default ".").
FROM --platform=$BUILDPLATFORM golang:1.27 AS build
ARG PACKAGE=.
ARG TARGETOS
ARG TARGETARCH
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -ldflags="-s -w" -o /app "$PACKAGE"

FROM gcr.io/distroless/static-debian13:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5
COPY --from=build /app /app
LABEL org.opencontainers.image.licenses="Apache-2.0"
# Every Go program using this template must handle --healthcheck (exit 0 when healthy).
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 CMD ["/app", "--healthcheck"]
ENTRYPOINT ["/app"]
