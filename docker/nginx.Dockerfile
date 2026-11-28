# Static frontend served by nginx. Context: a pnpm project whose build writes dist/.
FROM --platform=$BUILDPLATFORM node:26-slim AS build
WORKDIR /src
RUN npm install --global pnpm@12.23.0
COPY . .
RUN pnpm install --frozen-lockfile && pnpm build

FROM nginxinc/nginx-unprivileged:stable-alpine
COPY --from=build /src/dist /usr/share/nginx/html
LABEL org.opencontainers.image.licenses="Apache-2.0"
EXPOSE 8080
