# Built by build-mgr.sh: binaries are cross-compiled outside, one per arch.
FROM scratch
ARG TARGETARCH
ARG TARGETVARIANT
COPY bin/thinrdp-mgr-${TARGETARCH}${TARGETVARIANT} /thinrdp-mgr
VOLUME /data
EXPOSE 80 514/udp
ENTRYPOINT ["/thinrdp-mgr"]
