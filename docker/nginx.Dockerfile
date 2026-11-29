# Static frontend served by nginx. Context: a pnpm project whose build writes dist/.
FROM --platform=$BUILDPLATFORM node:26-slim AS build
WORKDIR /src
RUN npm install --global pnpm@12.23.0
COPY . .
RUN pnpm install --frozen-lockfile && pnpm build

FROM nginxinc/nginx-unprivileged:stable-alpine@sha256:f5116ed4606f3eb015dd4a8e28cb9b351476dc0ad4bc6e9f93b19cec130cdf03
COPY --from=build /src/dist /usr/share/nginx/html
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
