# Static Go binary. Context: the module root. Build argument: PACKAGE (default ".").
FROM --platform=$BUILDPLATFORM golang:1.27 AS build
ARG PACKAGE=.
ARG TARGETOS
ARG TARGETARCH
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -ldflags="-s -w" -o /app "$PACKAGE"

FROM gcr.io/distroless/static-debian13:nonroot
COPY --from=build /app /app
LABEL org.opencontainers.image.licenses="Apache-2.0"
ENTRYPOINT ["/app"]
