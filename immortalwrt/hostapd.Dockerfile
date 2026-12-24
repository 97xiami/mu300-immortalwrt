FROM debian:trixie
# Host tools for building the MU300 package set inside the ImmortalWrt SDK.
# The SDK ships the cross toolchain and host tools; this image supplies the
# basic system utilities those tools and the package build scripts call.
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get -o APT::Sandbox::User=root update && apt-get -o APT::Sandbox::User=root install -y --no-install-recommends \
    bc bison build-essential ca-certificates cpio curl file flex gawk gettext git \
    libelf-dev liblzma-dev libncurses-dev libssl-dev libzstd-dev patch perl pkg-config \
    python3 python3-setuptools rsync swig unzip util-linux wget xz-utils zlib1g-dev zstd \
    && rm -rf /var/lib/apt/lists/*
