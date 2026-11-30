# syntax=docker/dockerfile:1

# ---------- Stage 1: build the Flutter web app ----------
FROM debian:12-slim AS build

# Pin the Flutter version (matches the Dart SDK ^3.13.7 required by pubspec.yaml)
ARG FLUTTER_VERSION=3.47.9
# Address the browser uses to reach the API (baked into the compiled app)
ARG API_URL=http://localhost:3000

ENV FLUTTER_HOME=/opt/flutter \
    PUB_CACHE=/root/.pub-cache \
    PATH=/opt/flutter/bin:$PATH

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates curl git unzip xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Shallow-clone only the pinned Flutter tag, then pre-download web tooling only
RUN git clone --depth 1 --branch ${FLUTTER_VERSION} \
        https://github.com/flutter/flutter.git ${FLUTTER_HOME} \
    && git config --global --add safe.directory ${FLUTTER_HOME} \
    && flutter config --no-analytics --enable-web \
    && flutter precache --web

WORKDIR /app

# Copy dependency manifests first so `pub get` is cached until they change
COPY pubspec.yaml pubspec.lock ./
RUN --mount=type=cache,target=/root/.pub-cache flutter pub get

# Copy the sources and build an optimized release bundle
COPY . .
RUN --mount=type=cache,target=/root/.pub-cache \
    flutter build web --release --dart-define=API_URL=${API_URL}

# ---------- Stage 2: tiny, unprivileged runtime image ----------
FROM nginxinc/nginx-unprivileged:1.27-alpine AS runtime

# Static-site config (SPA fallback, caching, gzip, security headers)
COPY nginx.conf /etc/nginx/conf.d/default.conf

# Only the compiled output is shipped; no SDK, no sources
COPY --from=build /app/build/web /usr/share/nginx/html

# nginx-unprivileged runs as user "nginx" (non-root) and listens on 8080
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1

CMD ["nginx", "-g", "daemon off;"]
