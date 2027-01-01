# audiomuse-aio

[AudioMuse-AI](https://github.com/NeptuneHub/AudioMuse-AI) in one container, for Unraid: web app, queue workers, maintenance, restart listener and PostgreSQL 15 under one supervisord. It is built on top of the upstream image and does not fork the application.

- Web UI on port 8000. PostgreSQL listens on 127.0.0.1 inside the container only.
- Everything persistent is in `/config`: `postgres/`, `plugins/{web,worker}/`, `secrets/`, `tls/`, `backup/`.
- Downloaded audio goes to `/app/temp_audio` (mount it elsewhere if you like).
- Same CPU requirement as upstream (x86_64 with AVX2, or arm64).

## Image

GitHub Actions publishes `ghcr.io/poag/audiomuse-aio` (x86_64) on every push to `main` that changes more than documentation: `latest`, plus the upstream version (`3.9.0`).

## Build

To build it yourself instead:

```bash
git clone https://github.com/Poag/audiomuse-aio.git
```

```bash
cd audiomuse-aio && docker build -t audiomuse-aio:latest .
```

The upstream version is a build argument (default `3.9.0`):

```bash
docker build --build-arg AUDIOMUSE_TAG=3.9.0 -t audiomuse-aio:latest .
```

The build fails on purpose if upstream has added, removed or changed a supervised program, so `rootfs/opt/aio/supervisord.conf` cannot silently fall behind.

## Run

Unraid: use the template [`audiomuse-aio.xml`](https://github.com/Poag/docker-xml/blob/claude/confident-tesla-lj8tby/templates/audiomuse-aio.xml) (not yet on `main` there; copy it from the branch to `/boot/config/plugins/dockerMan/templates-user/my-audiomuse.xml`, then Docker, Add Container).

Dockhand or Docker Compose: deploy [`compose.yaml`](compose.yaml). In Dockhand, paste it into a new stack or add a Git stack with compose path `compose.yaml`. Optional variables: `AUDIOMUSE_PORT` (8000), `AUDIOMUSE_CONFIG` (`/mnt/docker/sys/DockerConf/audiomuse`), `AUDIOMUSE_IMAGE_TAG` (`latest`), `TZ`, `POSTGRES_PASSWORD`.

Plain Docker:

```bash
docker run -d --name audiomuse -p 8000:8000 -v /mnt/docker/sys/DockerConf/audiomuse:/config -e TZ=Europe/London --restart unless-stopped --stop-timeout 120 --shm-size 256m ghcr.io/poag/audiomuse-aio:latest
```

Then open `http://<host>:8000` and follow the Setup Wizard.

| Variable | Default | Notes |
|---|---|---|
| `POSTGRES_PASSWORD` | random | Generated on first boot and stored in `/config/secrets/postgres_password` (0600). Never logged. If set, it overrides the file; it does not change the password of an existing database. |
| `POSTGRES_USER` | `audiomuse` | Fixed at first boot. |
| `POSTGRES_DB` | `audiomusedb` | Fixed at first boot. |
| `POSTGRES_PORT` | `5432` | Internal only; change it only with host networking. |
| `TEMP_DIR` | `/app/temp_audio` | `web/` and `worker/` are created inside. |
| `TZ` | `UTC` | |
| `AIO_DEFAULT_WORKERS` | `1` | Albums analysed at once (1 to 16). Each worker loads its own models, so memory use grows with it. |

The data directory is initialised only when `/config/postgres` is missing or empty. The container refuses to start if it holds anything other than a PostgreSQL 15 cluster.

## Navidrome plugin

On the host that runs Navidrome, with `ND_PLUGINS_ENABLED=true` and `ND_AGENTS=audiomuseai,...` already set on its container:

```bash
curl -fsSLo /tmp/install-navidrome-plugin.sh https://raw.githubusercontent.com/Poag/audiomuse-aio/main/scripts/install-navidrome-plugin.sh
```

```bash
AUDIOMUSE_URL=http://<audiomuse-host>:8000 bash /tmp/install-navidrome-plugin.sh
```

It asks for the AudioMuse-AI API token, installs plugin v12, enables it and restarts Navidrome. Set `NAVIDROME_CONTAINER` if the container is not called `navidrome`.

## Nvidia GPU

Use the `latest-nvidia` image (also `3.9.0-nvidia`) with [`compose.nvidia.yaml`](compose.nvidia.yaml). It needs the Nvidia container runtime, driver 580 or newer and a Turing or newer card; upstream suggests 8 GB of video memory. On Unraid without Compose: set the repository to `ghcr.io/poag/audiomuse-aio:latest-nvidia`, add `--runtime=nvidia` to Extra Parameters and add the variables `NVIDIA_VISIBLE_DEVICES=all`, `NVIDIA_DRIVER_CAPABILITIES=compute,utility` and `USE_GPU_CLUSTERING=true`. It is the same database and `/config`, so you can switch an existing install.

## Stopping

`docker stop` stops the app processes first, then PostgreSQL with a fast shutdown. In testing it took about 2 seconds, including during an analysis job, and the next start logged no crash recovery. The interrupted job resumed by itself.

Allow more on a busy library: the app processes stop one after another with up to 5 seconds each before PostgreSQL is told to stop. `--stop-timeout 120` sets the default for `docker stop`. Unraid's web UI has its own global setting (Settings, Docker, advanced view, default 10 seconds); set it to 60. Whether Unraid honours a container's own `--stop-timeout` is not confirmed.

## Upgrade

Back up first. To move to a newer AudioMuse-AI, change `ARG AUDIOMUSE_TAG` in the `Dockerfile` and push to `main`; the workflow publishes a new `latest`. Then update the container: Unraid, Docker, Check for Updates; Dockhand or Compose, pull and redeploy.

A rebuild also picks up PostgreSQL 15 minor releases. A PostgreSQL major upgrade is not handled: this image only runs 15.

## Backup

Online dump of the database:

```bash
docker exec audiomuse runuser -u postgres -- /usr/lib/postgresql/15/bin/pg_dump -Fc -d audiomusedb > audiomuse.dump
```

`/config/secrets` holds the database password and `/config/plugins` the installed plugins; copy those too, or take a cold copy of everything:

```bash
docker stop audiomuse
```

```bash
tar -C /mnt/docker/sys/DockerConf -czf audiomuse-config.tar.gz audiomuse
```

```bash
docker start audiomuse
```

Restore a dump (stop the app processes first):

```bash
docker exec audiomuse supervisorctl -c /etc/supervisor/conf.d/supervisord.conf stop flask queue-worker-default queue-worker-high queue-maintenance config-restart-listener
```

```bash
docker exec -i audiomuse runuser -u postgres -- /usr/lib/postgresql/15/bin/pg_restore --clean --if-exists -d audiomusedb < audiomuse.dump
```

```bash
docker restart audiomuse
```

The app's own Backup page also works. It runs inside the container and uses `/config/backup` while working.

## Tested

On 31 December 2026, with AudioMuse-AI 3.9.0, on x86_64 Docker (not on Unraid), against a throwaway Navidrome holding synthetic audio:

- A fresh start reaches the Setup Wizard; saving it restarts the web app and workers through the restart listener.
- Analysis jobs run end to end, and survive stopping, removing and recreating the container.
- A catalogue plugin installs for both the web app and the workers.
- The dump and restore commands above, and the app's own Backup page restore.
- Refusal to start on a non-15 or unrecognised data directory, a missing password file or a wrong password.
- The healthcheck fails when either the web app or PostgreSQL is stopped.

Not tested: Unraid itself, arm64, a GPU, a real music library, or an upgrade to a newer upstream version.

## Licence

AGPL-3.0-only, the same as [AudioMuse-AI](https://github.com/NeptuneHub/AudioMuse-AI); see [LICENSE](LICENSE). The image contains AudioMuse-AI and the models its image downloads, which keep their own terms.
