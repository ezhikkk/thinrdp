FROM debian:trixie
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential gcc g++ make file wget curl ca-certificates cpio unzip rsync bc \
    python3 perl git libncurses-dev patch gzip bzip2 xz-utils tar which findutils \
    libelf-dev libssl-dev flex bison nasm uuid-dev pkg-config && rm -rf /var/lib/apt/lists/* \
 && useradd -m -u 1000 builder && mkdir /work && chown builder /work
USER builder
WORKDIR /work
