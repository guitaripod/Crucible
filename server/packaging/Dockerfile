# Built by `server/scripts/release.sh image` from the release's own binaries, for every platform on one machine: the packages are
# laid out by the builder, so nothing of the other platform is ever run, and the shell's commands are linked as its own setup would.
FROM --platform=$BUILDPLATFORM alpine:3.22 AS packages
ARG TARGETARCH
RUN arch="$([ "$TARGETARCH" = arm64 ] && echo aarch64 || echo x86_64)" \
    && apk add --no-cache --no-scripts --initdb --root /out --arch "$arch" --keys-dir "/usr/share/apk/keys/$arch" \
        --repositories-file /etc/apk/repositories ffmpeg ca-certificates-bundle tzdata \
    && for name in $(busybox --list); do [ -e "/out/bin/$name" ] || ln -s busybox "/out/bin/$name"; done \
    && mkdir -p /out/tmp /out/config && chmod 1777 /out/tmp
COPY crucible-server-${TARGETARCH} /out/usr/local/bin/crucible-server
RUN chmod 755 /out/usr/local/bin/crucible-server

FROM scratch
COPY --from=packages /out /
LABEL org.opencontainers.image.source="https://github.com/guitaripod/Crucible" \
      org.opencontainers.image.description="Companion to Plex for Crucible: search in your own words, recaps and subtitles from a model you choose" \
      org.opencontainers.image.licenses="GPL-3.0-only"
ENV PATH=/usr/local/bin:/usr/bin:/bin CRUCIBLE_SERVER_HOME=/config
VOLUME /config
EXPOSE 32500
ENTRYPOINT ["crucible-server"]
CMD ["serve", "--set-up-first"]
