# syntax=docker/dockerfile:1
# All-in-one AudioMuse-AI: the upstream image plus PostgreSQL 15.
ARG AUDIOMUSE_TAG=3.9.0
FROM ghcr.io/neptunehub/audiomuse-ai:${AUDIOMUSE_TAG}

COPY rootfs/ /

# Fail the build if upstream added, removed or changed a supervised program.
# Must run before upstream's supervisord.conf is replaced.
RUN python3 /opt/aio/check_upstream.py /etc/supervisor/conf.d/supervisord.conf /opt/aio/supervisord.conf \
    && cp /opt/aio/supervisord.conf /etc/supervisor/conf.d/supervisord.conf

# Ubuntu 24.04 ships PostgreSQL 16, so 15 comes from the PGDG repository.
# create_main_cluster=false: the data directory is created at first boot in /config.
RUN set -eux; \
    mkdir -p /etc/postgresql-common/createcluster.d; \
    echo "create_main_cluster = false" > /etc/postgresql-common/createcluster.d/aio.conf; \
    /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends postgresql-15; \
    rm -rf /var/lib/apt/lists/*; \
    /usr/lib/postgresql/15/bin/postgres --version; \
    chmod +x /opt/aio/*.sh

VOLUME ["/config"]
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=10s --start-period=180s --retries=3 CMD ["/opt/aio/healthcheck.sh"]

ENTRYPOINT ["/opt/aio/entrypoint.sh"]
CMD []
