ARG BASE_IMAGE=debian:trixie
FROM ${BASE_IMAGE}
ARG DSC

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        debhelper \
        dpkg-dev \
        ca-certificates \
        curl \
    && rm -rf /var/lib/apt/lists/*

# A pinned stable Rust from rustup, not the suite's rustc: upstream needs
# edition 2024 and rust-version 1.93, which no suite's toolchain meets
# everywhere. Cargo refuses a toolchain older than rust-version. Bump the pin
# on purpose. debian/rules finds it under /opt/rust.
ARG RUST_TOOLCHAIN=1.101.0
ENV RUSTUP_HOME=/opt/rust/rustup CARGO_HOME=/opt/rust/cargo
RUN curl -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path \
        --profile minimal --default-toolchain "${RUST_TOOLCHAIN}" \
    && /opt/rust/cargo/bin/rustc --version

WORKDIR /build
COPY msedit_* /build/
RUN dpkg-source -x "${DSC}" src

WORKDIR /build/src
# apt-get build-dep on the unpacked source, not mk-build-deps: devscripts pulls
# libwww-perl and the openssl perl stack, which sid breaks during transitions.
RUN apt-get update \
    && apt-get build-dep -y --no-install-recommends ./ \
    && rm -rf /var/lib/apt/lists/*

RUN dpkg-buildpackage -b -us -uc

RUN mkdir -p /out && cp /build/*.deb /out/
