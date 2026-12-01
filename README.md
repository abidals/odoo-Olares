# Odoo on Olares

A self-hosted [Odoo Community 20](https://github.com/odoo/odoo) chart for
[Olares](https://olares.com), using the official upstream multi-arch image and
Olares system PostgreSQL.

This is an independent chart, not the Odoo build shipped in the Olares Market.
It is designed to be installed on any Olares instance (amd64 or arm64).

## What you get

- Odoo Community 20 (`docker.io/odoo:20.0-20261123`)
- System PostgreSQL middleware (no database container in the pod)
- Persistent filestore, sessions and add-ons in the app data volume
- Daily compressed PostgreSQL dump in `Data/odoo/backups` (14-day retention)
- Public entrance protected by Odoo's own login
- Runs as uid/gid 1000, non-root, read-only root filesystem, all capabilities dropped

## Requirements

- Olares `>= 1.12.6`
- A node with `amd64` or `arm64`
- `olares-cli` logged in (`olares-cli profile list`)

## Install

### From a GitHub release

```bash
curl -LO https://github.com/abidals/odoo-Olares/releases/download/v1.0.0/odoo-1.0.0.tgz
olares-cli market upload odoo-1.0.0.tgz
```

Then open **Market → Local Sources → Upload → Odoo → Install** and enter the
administrator email and password on the install screen. Using the UI keeps the
password out of your shell history.

If you prefer the CLI, required environment variables must be supplied at
install time. Note that `--env` exposes the password to your process list and
shell history:

```bash
olares-cli market install odoo -s upload --version 1.0.0 --watch \
  --env ADMIN_EMAIL=you@example.com \
  --env ADMIN_PASSWORD='choose-a-strong-password'
```

### From source

```bash
git clone https://github.com/abidals/odoo-Olares.git
cd odoo-Olares
olares-cli chart lint ./odoo
olares-cli chart package ./odoo -o dist
olares-cli market upload dist/odoo-1.0.0.tgz
```

Then install `odoo` from the Local Sources upload bucket as above.

## First start

The first start initializes the database and creates the administrator account
from the credentials you entered. This can take a few minutes. Find the app URL
under **Settings → Applications** (or `olares-cli settings apps list`).

After logging in:

1. Change the administrator password if needed (Settings → Users).
2. Configure outgoing email (Settings → Technical → Outgoing Mail Servers) or
   set the Olares SMTP values before installing.
3. Install the Odoo apps you need.

## Data, storage and backups

| What | Where | Survives upgrade | Survives uninstall |
| --- | --- | --- | --- |
| Filestore, sessions, add-ons | `Data/odoo` | Yes | Yes (unless `--delete-data`) |
| Odoo database | Olares system PostgreSQL | Yes | Usually; keep the dump |
| Database dumps | `Data/odoo/backups` | Yes | Yes (unless `--delete-data`) |

A dump named `odoo-YYYYMMDD-HHMMSS.dump` is written daily at 03:00 and pruned
after 14 days. To take an immediate backup, trigger the `odoo-backup` CronJob
manually or run `pg_dump` from the app container.

To restore a dump, use `pg_restore` against the Odoo database. The connection
details and password are in the `odoo-config` Secret in the app namespace
(`olares-cli cluster pod exec` can read `/etc/odoo/odoo.conf` inside the pod).
Stop write traffic before restoring.

## Upgrade

Chart upgrade (storage, security, metadata, images):

```bash
# edit the chart, bump Chart.yaml version and OlaresManifest metadata.version
olares-cli chart lint ./odoo
olares-cli chart package ./odoo -o dist
olares-cli market upload dist/odoo-<new-version>.tgz
olares-cli market upgrade odoo -s upload --version <new-version> --watch
```

Odoo version upgrade: update the image tag in `values.yaml` and the versions in
`Chart.yaml` / `OlaresManifest.yaml`, take a backup first, then upgrade. Minor
releases usually only need a restart; module changes may require
`odoo -u all`. Major releases have their own migration path — see
[`PLAN-odoo.md`](PLAN-odoo.md).

## Uninstall

```bash
olares-cli market uninstall odoo --watch
```

`Data/odoo` (filestore, add-ons, backups) is retained on a normal uninstall.
Do **not** pass `--delete-data` unless you want that data deleted as well.

## Security notes

- The entrance is public so users can reach the Odoo login page; Odoo performs
  authentication.
- No default administrator password: it is set from your install input.
- The database manager is disabled (`list_db = False`) and Odoo runs behind the
  Olares proxy with `proxy_mode = True`.
- The container runs as uid/gid 1000 with a read-only root filesystem and all
  Linux capabilities dropped.

## Troubleshooting

```bash
olares-cli market status odoo -s upload
olares-cli cluster pod list -n odoo-<owner>
olares-cli cluster container logs odoo-<owner>/<pod>/odoo
```

- **Stuck initializing**: the first start may take a few minutes while the base
  database is created.
- **Login fails**: confirm the admin email/password you entered at install; the
  account is only created on the first successful initialization.
- **Large uploads fail**: uploads are allowed up to 2 GiB by default. The
  entrance proxy is set to no request timeout.

## License

The chart in this repository is MIT licensed. Odoo itself is LGPL-3.0.
