FROM debian:trixie-slim AS build
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       build-essential clang lld wasi-libc meson ninja-build pkg-config python3 valac \
       libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev libjson-glib-dev \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY . .
RUN meson setup build --buildtype=release --wrap-mode=nodownload -Ddemo=enabled -Dtests=enabled \
    && meson compile -C build \
    && meson test -C build --print-errorlogs

FROM debian:trixie-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       libglib2.0-0t64 libsoup-3.0-0 libsqlite3-0 libpq5 libssl3t64 libjson-glib-1.0-0 \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/build/valareborn-demo /usr/local/bin/valareborn-demo
WORKDIR /app
RUN chown 10001:10001 /app
USER 10001:10001
ENV VR_BIND_ALL=1 PORT=8080
EXPOSE 8080
ENTRYPOINT ["valareborn-demo"]
CMD ["serve"]
