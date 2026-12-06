# Static frontend served by nginx. Context: a pnpm project whose build writes dist/.
FROM --platform=$BUILDPLATFORM node:26-slim AS build
WORKDIR /src
# pnpm's own install script puts its native binary in place; without it pnpm fails under task.
RUN npm install --global pnpm@12.26.0 # NOSONAR
COPY . .
RUN pnpm install --frozen-lockfile && pnpm build

FROM nginxinc/nginx-unprivileged:stable-alpine@sha256:f5116ed4606f3eb015dd4a8e28cb9b351476dc0ad4bc6e9f93b19cec130cdf03
COPY --from=build /src/dist /usr/share/nginx/html
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --retries=3 CMD wget -q -T 2 -O /dev/null http://127.0.0.1:8080/ || exit 1
