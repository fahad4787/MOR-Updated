# Asterisk LTS for mor-next, built from the official source on Ubuntu 24.04.
# Two stages: build in a full image, then copy only the installed files into a small runtime image.
ARG UBUNTU=ubuntu:24.04

FROM ${UBUNTU} AS build
ARG ASTERISK_VERSION=24.0.0
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq && apt-get install -y --no-install-recommends \
      build-essential ca-certificates curl wget bzip2 patch pkg-config python3 \
      libedit-dev libjansson-dev libxml2-dev libsqlite3-dev uuid-dev libssl-dev \
      libcurl4-openssl-dev libsrtp2-dev libspeex-dev libspeexdsp-dev libogg-dev libvorbis-dev \
      libopus-dev libgsm1-dev libunbound-dev libspandsp-dev libtiff-dev unixodbc-dev \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /usr/src
# Official release tarball, checked against its published SHA-256 sum.
RUN curl -fsSLO https://downloads.asterisk.org/pub/telephony/asterisk/releases/asterisk-${ASTERISK_VERSION}.tar.gz \
 && curl -fsSLO https://downloads.asterisk.org/pub/telephony/asterisk/releases/asterisk-${ASTERISK_VERSION}.sha256 \
 && sha256sum -c asterisk-${ASTERISK_VERSION}.sha256 \
 && tar xzf asterisk-${ASTERISK_VERSION}.tar.gz && rm asterisk-${ASTERISK_VERSION}.tar.gz
WORKDIR /usr/src/asterisk-${ASTERISK_VERSION}
RUN ./configure --with-pjproject-bundled --with-jansson-bundled=no --libdir=/usr/lib >/dev/null \
 && make menuselect.makeopts \
 && menuselect/menuselect \
      --disable BUILD_NATIVE \
      --enable CORE-SOUNDS-EN-GSM --enable MOH-OPSOUND-GSM \
      --disable-category MENUSELECT_TESTS \
      menuselect.makeopts \
 && make -j"$(nproc)" >/dev/null \
 && make install DESTDIR=/staging >/dev/null \
 && make samples DESTDIR=/staging >/dev/null \
 && rm -rf /staging/usr/include
# Ubuntu has /var/run as a link to /run; copying a real /var/run over it fails.
RUN rm -rf /staging/var/run

FROM ${UBUNTU}
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC
RUN apt-get update -qq && apt-get install -y --no-install-recommends \
      ca-certificates libedit2 libjansson4 libxml2 libsqlite3-0 libuuid1 libssl3t64 libcurl4t64 \
      libsrtp2-1 libspeex1 libspeexdsp1 libogg0 libvorbis0a libvorbisenc2 libvorbisfile3 libopus0 \
      libgsm1 libunbound8 libspandsp2t64 libtiff6 libodbc2 sngrep \
      msmtp \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --home /var/lib/asterisk --shell /usr/sbin/nologin asterisk
COPY --from=build /staging/ /
# Mail program for voicemail emails (voicemail.conf mailcmd), with the same safety modes as the web app.
COPY mor-sendmail /usr/local/bin/mor-sendmail
# Sample configs stay in /etc/asterisk-samples for reference; the real config is mounted from ./asterisk.
RUN mv /etc/asterisk /etc/asterisk-samples && mkdir -p /etc/asterisk \
 && mkdir -p /var/run/asterisk /var/log/asterisk /var/spool/asterisk /var/lib/asterisk \
 && chown -R asterisk:asterisk /var/run/asterisk /var/log/asterisk /var/spool/asterisk /var/lib/asterisk
EXPOSE 5060/udp 5060/tcp
CMD ["/usr/sbin/asterisk", "-f", "-U", "asterisk", "-G", "asterisk", "-vvv"]
