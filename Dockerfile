ARG UBI_HASH=9.8-1789460941
FROM golang:1.26-alpine AS go-builder
ARG TARGETARCH
ARG TARGETOS
# https://stackoverflow.com/questions/36279253/go-compiled-binary-wont-run-in-an-alpine-docker-container-on-ubuntu-host
RUN apk add --no-cache libc6-compat gcc musl-dev
COPY go.mod /src/go.mod
COPY go.sum /src/go.sum
WORKDIR /src
ARG LOCAR_VERSION=0.5.0
ADD --chmod=655 https://github.com/weka/locar/releases/download/$LOCAR_VERSION/locar-$LOCAR_VERSION-$TARGETOS-$TARGETARCH locar
RUN go mod download
ARG VERSION
RUN echo Building binaries version $VERSION for architecture $TARGETARCH
RUN echo Downloading required Go modules
ADD go.mod /src/go.mod
# Need to add true in between to avoid "failed to get layer"
# https://stackoverflow.com/questions/51115856/docker-failed-to-export-image-failed-to-create-image-failed-to-get-layer
RUN true
ADD go.sum /src/go.sum
RUN true
ADD pkg /src/pkg
RUN true
ADD cmd /src/cmd
RUN true


RUN echo Building package
# Every cmd package in one invocation: a single -X main.version stamps all of them, so wait-for-leader
# and the metrics server report the same version as the plugin instead of an empty one, and the shared
# dependency graph is compiled once rather than once per binary.
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -a -ldflags "-X main.version=$VERSION -extldflags '-static'" -o "/bin/" /src/cmd/...

FROM registry.access.redhat.com/ubi9-minimal:${UBI_HASH}
LABEL maintainers="WekaIO, LTD"
LABEL description="Weka CSI Driver"

# NOTE: usbutils removed — unavailable in UBI9-minimal repos. Install from EPEL if USB
# device discovery is ever needed.
RUN microdnf install -y util-linux libselinux-utils pciutils \
    procps less container-selinux && \
    microdnf clean all && rm -rf /var/cache/dnf

# nfs-utils supplies /sbin/mount.nfs. The NFS transport needs it at runtime. UBI does not ship it,
# so it comes from Rocky BaseOS; includepkgs limits that repo to what UBI lacks, so Rocky's newer
# builds of shared packages (systemd, python3-pip-wheel, ...) cannot replace the UBI ones.
RUN rpm --import https://dl.rockylinux.org/pub/rocky/RPM-GPG-KEY-Rocky-9 && \
    printf '%s\n' \
      '[rocky-baseos]' \
      'name=Rocky Linux 9 - BaseOS' \
      'baseurl=https://dl.rockylinux.org/pub/rocky/9/BaseOS/$basearch/os/' \
      'gpgcheck=1' \
      'gpgkey=https://dl.rockylinux.org/pub/rocky/RPM-GPG-KEY-Rocky-9' \
      'includepkgs=nfs-utils gssproxy rpcbind quota quota-nls libnfsidmap libev libverto-libev libbasicobjects libcollection libini_config libref_array e2fsprogs-libs' \
      'enabled=1' > /etc/yum.repos.d/rocky-baseos.repo && \
    microdnf install -y nfs-utils && \
    rm -f /etc/yum.repos.d/rocky-baseos.repo && \
    microdnf clean all && rm -rf /var/cache/dnf /var/cache/yum
RUN mkdir -p /licenses
COPY LICENSE /licenses
LABEL maintainer="csi@weka.io"
LABEL name="WEKA CSI Plugin"
LABEL vendor="weka.io"
LABEL summary="This image is used by WEKA CSI Plugin and incorporates both Controller and Node modules"
LABEL description="Container Storage Interface (CSI) plugin for WEKA - the data platform for AI"
LABEL url="https://www.weka.io"
COPY --from=go-builder /bin/wekafsplugin /wekafsplugin
COPY --from=go-builder /bin/wait-for-leader /wait-for-leader
COPY --from=go-builder /src/locar /locar
ARG binary=/bin/wekafsplugin
EXPOSE 2049 111/tcp 111/udp
# Default to a non-root user, as Red Hat certification requires (RunAsNonRoot). The driver itself needs
# root to mount, so whatever deploys this image must set runAsUser: 0 on the plugin containers.
USER 65532:65532
ENTRYPOINT ["/wekafsplugin"]
