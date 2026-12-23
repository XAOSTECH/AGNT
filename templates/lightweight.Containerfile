FROM docker.io/ubuntu:26.04

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y \
        ca-certificates \
        curl \
        tar \
        zstd \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/agnt

CMD ["tail", "-f", "/dev/null"]
