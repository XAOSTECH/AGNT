ARG CUDA_BASE_IMAGE

FROM ${CUDA_BASE_IMAGE}

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y \
        build-essential \
        ca-certificates \
        cmake \
        curl \
        git \
        jq \
        ninja-build \
        pkg-config \
        tar \
        zstd \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/agnt

CMD ["tail", "-f", "/dev/null"]
