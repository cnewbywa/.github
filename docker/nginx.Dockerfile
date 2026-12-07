# Static frontend served by nginx. Context: a pnpm project whose build writes dist/.
FROM --platform=$BUILDPLATFORM node:26-slim AS build
WORKDIR /src
# pnpm's own install script puts its native binary in place; without it pnpm fails under task.
RUN npm install --global pnpm@12.26.0 # NOSONAR
COPY . .
RUN pnpm install --frozen-lockfile && pnpm build

FROM nginx/nginx-unprivileged:stable-alpine@sha256:6d0c064fead7c19190cfaefb10a39281936be40cf2420da36596c74b4ebd82fd
# The base already runs as this user; said here so that it is visible and checked.
USER 101
COPY --from=build /src/dist /usr/share/nginx/html
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --retries=3 CMD wget -q -T 2 -O /dev/null http://127.0.0.1:8080/ || exit 1
