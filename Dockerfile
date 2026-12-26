FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS build
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates clang g++ curl git unzip zip xz-utils libglu1-mesa && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch 3.47.5 https://github.com/flutter/flutter.git /opt/flutter
ENV PATH="/opt/flutter/bin:${PATH}"
RUN flutter config --no-analytics && flutter precache --web
WORKDIR /app
COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get --enforce-lockfile
COPY . .

FROM build AS test
RUN flutter analyze && flutter test

FROM test AS publish
RUN flutter build web --release --no-pub && sh tool/fingerprint-web.sh

FROM nginx/nginx-unprivileged:1.30.7-alpine3.24@sha256:0c53a1f2890c3526bfd201440f0fd3970e5b78f80630f58284aad0d34b5ec7bd AS final
USER 0
# Patches newer than the pinned image. CI sets OS_PATCHES to the date so that no older cached layer is reused.
ARG OS_PATCHES
RUN apk --no-cache upgrade
USER 101
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=publish /app/build/web /usr/share/nginx/html
EXPOSE 3000
