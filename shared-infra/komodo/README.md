# Komodo: deploy your Docker apps from a browser

[Komodo](https://komo.do) shows every container on the Pi, its logs and its health, and deploys an app when you press a button. This folder runs it next to the shared Caddy.

```
git tag v0.1.12 ─► GitHub Actions: test, build ARM64 image ─► GHCR
                                                               │
You ─► Cloudflare Access ─► Tunnel ─► Caddy ─► Komodo Core ─► agent ─► docker compose up
```

GitHub never connects to the Pi. You choose the version, and the Pi pulls it.

| Container | Job | Reachable from |
|---|---|---|
| `core` | Web UI and API | Caddy, and `127.0.0.1:9120` on the Pi |
| `periphery` | Agent that runs `docker` | Nothing. It dials out to Core |
| `mongo` | Komodo's own settings and history | Core only |

## Read this first

**Komodo can do anything root can do on this Pi.** The agent holds the Docker socket. Treat its login like your SSH key.

**Never run a version older than 2.4.0.** Several serious holes were published in 2026, among them:

| CVE | What it allowed | Affected |
|---|---|---|
| [CVE-2026-110631](https://www.vulncheck.com/advisories/komodo-through-2.3.3-periphery-agent-unauthenticated-rce-via-default-configuration) | Commands as root through an open agent port, no login | up to 2.3.4 |
| [CVE-2026-133538](https://vuln.today/cve/CVE-2026-133538) | Forged logins when the example `jwt_secret` was kept | 1.13.0 to 2.3.4 |
| [CVE-2026-158827](https://www.rescana.com/post/komodo-cve-2026-158827-api-key-authentication-bypass-account-takeover-upgrade-to-2-4-0-now) | Account takeover from an API key's public part | 2.0.0 up to 2.4.0 |

This setup pins 2.4.0, generates the secrets, publishes no agent port and keeps Cloudflare Access in front.

**Why a subdomain?** Komodo has no setting for running under a path such as `/komodo`, so it uses `komodo.tinyserverlab.in`.

**Why MongoDB 7.0?** Komodo needs a MongoDB-compatible database and cannot use the shared PostgreSQL: the PostgreSQL options need a special extension, which would mean a second PostgreSQL. MongoDB 8 [crashes or refuses to start on some newer Linux kernels](https://jira.mongodb.org/browse/SERVER-125742), and this was [reported on a Pi 5](https://jira.mongodb.org/browse/SERVER-129295). MongoDB lists 7.0 as supported on all of them. Don't change it to `latest`.

## Already running Komodo?

Check before anything else:

```bash
docker ps -a --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}' | grep -i -E 'komodo|names'
docker volume ls | grep -i komodo
```

Nothing listed: carry on with step 1. Otherwise **don't start this folder on top of it**, because the project and volume names can clash. `setup.sh` stops for the same reason. Take a database backup, then upgrade the install you have to 2.4.0 with the [official notes](https://komo.do/docs/releases/v2.4.0). There is no simple way back without that backup.

## 1. Put Cloudflare Access in front

Do this before Komodo runs, so its login page is never public.

1. Cloudflare dashboard: **Zero Trust > Access controls > Applications > Create new application > Self-hosted and private**.
2. **Add public hostname**: `komodo.tinyserverlab.in`.
3. Add an **Allow** policy that includes only your own email address.
4. Set a short session duration, then **Create**.

Then add the hostname to `config.yml` on the Pi, above the catch-all line:

```yaml
  - hostname: komodo.tinyserverlab.in
    service: http://127.0.0.1:8080
```

```bash
cloudflared tunnel route dns tinyserverlab komodo.tinyserverlab.in
sudo systemctl restart cloudflared
```

If the service reads `/etc/cloudflared/config.yml`, edit that copy.

**Check:** open the address in a private window. You must see Cloudflare's login, not Komodo or an error from Caddy.

## 2. Start Komodo

```bash
cd shared-infra/komodo
./setup.sh
docker compose --env-file core.env --env-file periphery.env up -d
docker compose --env-file core.env --env-file periphery.env ps
```

All three containers should say `healthy` within a minute or two. Then load the Caddy route:

```bash
docker exec shared-caddy caddy validate --config /etc/caddy/Caddyfile
docker restart shared-caddy
```

`restart` drops your other apps for a few seconds. It is used because `git pull` replaces the Caddyfile, and a running container keeps seeing the old one.

## 3. First login

1. Read the password with `grep INIT_ADMIN_PASSWORD core.env` and log in as `admin`.
2. Open your profile, set a new password and turn on two-factor login.
3. Under **Servers**, `pi5` should be `OK`.
4. Copy the keys somewhere safe that is **not** the Pi, such as your password manager. Without them, a database backup cannot be used:

```bash
docker cp komodo-infra-core-1:/config/keys ./keys-backup
# save the files, then:
rm -r ./keys-backup
```

## 4. First app: Keelwatch

Keelwatch goes first because it has no database, and its repo already builds signed ARM64 images on every version tag. Its compose file is in [`apps/keelwatch`](../../apps/keelwatch).

Put its password where the agent can find it. If you already run Keelwatch, copy the file you have:

```bash
sudo mkdir -p /etc/komodo/secrets
sudo cp /path/to/Keelwatch/keelwatch_password.txt /etc/komodo/secrets/
sudo chown 65532:65532 /etc/komodo/secrets/keelwatch_password.txt
sudo chmod 400 /etc/komodo/secrets/keelwatch_password.txt
```

New install: create the file with `openssl rand -base64 24 | sudo tee /etc/komodo/secrets/keelwatch_password.txt` and run the last two lines.

If it is already running, `docker compose ls` must show its project as `keelwatch`. Komodo then takes over the same containers and data. If the name differs, set that name as `project_name`, and change the `name:` line in the compose file too.

In Komodo:

1. **Syncs > New**, choose the UI-defined option and paste [`stacks/keelwatch.toml`](stacks/keelwatch.toml).
2. Copy any extra lines from your current Keelwatch `.env` into its `environment` block. To keep auditing your other compose files, add `STACKS_DIR = /your/stacks/folder`.
3. Check the pending change, then **Execute Sync**.
4. Open **Stacks > keelwatch** and press **Deploy**.

The state should become `Running`. "Deploy succeeded" only means Docker accepted it, so always look at the state too.

## 5. Update and roll back

| To | Do this |
|---|---|
| Release | In the app's repo: `git tag v0.1.12 && git push origin v0.1.12`, and wait for Actions to go green |
| Update | Stack > Environment: `KEELWATCH_TAG = 0.1.12`, Save, Deploy |
| Roll back | Put the old number back, Save, Deploy |

Image tags have no `v`. If the tag doesn't exist, the deploy fails and the running version stays up.

A rollback changes the code, not the data. If a release changed a database, restore the backup as well.

## Apps that use the shared PostgreSQL

Make every deploy take a backup first. In the Stack config, set **Pre Deploy** to:

```bash
umask 077 && mkdir -p /etc/komodo/backups && docker exec shared-postgres pg_dump -U pgadmin -Fc finance_db > /etc/komodo/backups/finance_db-$(date +%F-%H%M).dump
```

If the backup fails, the deploy stops. Use that app's own database name, and delete old dumps now and then. Restore steps are in the [shared infra guide](../README.md).

To move another app here, it needs an image built by Actions. Copy the `image` job from [Keelwatch's workflow](https://github.com/TinyServerLab/Keelwatch/blob/main/.github/workflows/ci.yml).

## Looking after it

- **Backups:** Komodo saves its own database daily to `/var/backups/komodo` and keeps 14. Copy that folder off the Pi.
- **Updating Komodo:** read the [release notes](https://github.com/moghtech/komodo/releases), back up, raise both image tags (`core.env` and `periphery.env`), then run the `up -d` command again. Update Komodo over SSH, not from Komodo.
- **Tunnel down:** `ssh -L 9120:127.0.0.1:9120 youruser@pi5lab.local`, then open `http://localhost:9120`.
- **Komodo down:** your apps keep running. Use `docker compose` over SSH as before.
- **Keelwatch will report the Docker socket mounted in `periphery`.** That is correct, and it is the reason for step 1.
