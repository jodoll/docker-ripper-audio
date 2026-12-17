FROM ubuntu:noble

# Install dependencies
RUN apt-get update \
  && apt-get upgrade -y \
  && apt-get install -y \
    lsscsi \
    setcd \
    abcde \
    cd-discid \
    curl \
    eject \
    eyed3 \
    flac \
    glyrc \
    id3v2 \
    jq \
    lame \
    libmusicbrainz-discid-perl \
    mkcue \
    speex \
    vorbis-tools \
    vorbisgain \
  && apt-get autoremove -y \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Move Files and set permissions
COPY root/ /
RUN chmod +x /etc/my_init.d/*.sh /usr/local/bin/eyeD3

CMD [ "/etc/my_init.d/ripper.sh" ]