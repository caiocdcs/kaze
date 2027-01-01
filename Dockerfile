# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# --- Web UI -------------------------------------------------------------
FROM node:22-alpine@sha256:83d923b3c7447fd998cbada9d918d67f64efc7375a104f4ce681f0e8cd496400 AS web
WORKDIR /web
# The pnpm version the lockfile was written with.
RUN npm install --global pnpm@12.9.0
COPY web/package.json web/pnpm-lock.yaml web/pnpm-workspace.yaml ./
RUN pnpm install --frozen-lockfile
COPY web/ ./
RUN --network=none pnpm build

# --- Static binary (musl) -----------------------------------------------
FROM rust:1.99-alpine@sha256:44819b27be4c97b0e4d7203bd2e02c4820f97700211b6a37fb4c246a2de59383 AS build
# A C toolchain for bundled SQLite and aws-lc (rustls).
RUN apk add --no-cache build-base cmake perl
WORKDIR /src
# Dependencies, compiled with empty crates: rebuilt only when a Cargo.toml or Cargo.lock changes.
COPY Cargo.toml Cargo.lock ./
COPY crates/kaze/Cargo.toml crates/kaze/
COPY crates/kaze-core/Cargo.toml crates/kaze-core/
COPY crates/kaze-sources/Cargo.toml crates/kaze-sources/
RUN mkdir crates/kaze/src crates/kaze-core/src crates/kaze-sources/src \
    && echo 'fn main() {}' > crates/kaze/src/main.rs \
    && touch crates/kaze-core/src/lib.rs crates/kaze-sources/src/lib.rs \
    && cargo build --release --locked --package kaze \
    && cargo clean --release --package kaze --package kaze-core --package kaze-sources
COPY .sqlx .sqlx
COPY crates crates
COPY --from=web /web/build web/build
# Queries are checked against the committed .sqlx/ metadata.
ENV SQLX_OFFLINE=true
RUN --network=none cargo build --release --frozen --package kaze \
    && mkdir -p /rootfs/data /rootfs/library

# --- Runtime --------------------------------------------------------------
# No shell or package manager.
FROM gcr.io/distroless/static-debian12:nonroot@sha256:afa5c872c891853ca7fcf1f12c3edb23f7eeef36189728842dd51042ff57f7ab
COPY --from=build /src/target/release/kaze /usr/local/bin/kaze
# Owned by the image's user, so a volume Docker creates for them is too.
COPY --from=build --chown=65532:65532 /rootfs/ /
ENV KAZE_LISTEN=0.0.0.0:6531 \
    KAZE_DATA_DIR=/data \
    KAZE_LIBRARY_DIR=/library
VOLUME ["/data", "/library"]
EXPOSE 6531
ENTRYPOINT ["kaze"]
CMD ["serve"]
