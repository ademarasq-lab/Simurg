FROM rust:1.83-alpine AS builder
WORKDIR /src
RUN apk add --no-cache musl-dev
COPY Cargo.toml ./
COPY src ./src
ARG SOURCE_DATE_EPOCH=1760000000
ENV RUSTFLAGS="--remap-path-prefix=/src=/build --remap-path-prefix=/usr/local/cargo=/cargo"
RUN cargo build --release

FROM scratch
COPY --from=builder /src/target/release/simurg_dropbox /simurg_dropbox
USER 65532:65532
ENTRYPOINT ["/simurg_dropbox"]
