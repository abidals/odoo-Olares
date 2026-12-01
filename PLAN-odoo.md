# PLAN — Odoo on Olares

Context and runbook for maintaining, upgrading and troubleshooting this chart.
Keep this file updated whenever the chart changes.

## Identity

| Field | Value |
| --- | --- |
| App name / id | `odoo` |
| Chart version | `1.0.2` |
| Upstream app | Odoo Community 20 |
| App version | `20.0-20261123` |
| Image | `docker.io/odoo:20.0-20261123` (official, multi-arch) |
| Architectures | `amd64`, `arm64` |
| Category / tags | `workspace` / `ecommerce`, `crm`, `finance`, `erp` |
| Submitter | `abidals` |
| Repo | https://github.com/abidals/odoo-Olares |

## Architecture

```
Olares entrance (public, :8069)
        |
        v
Service odoo:8069
        |
        v
Deployment odoo (1 replica, strategy Recreate)
  init-permissions (beclab/aboveos-busybox, root, chown 1000:1000)
  init-odoo        (odoo image, uid 1000; init DB + admin + settings)
  odoo             (odoo image, uid 1000; read-only rootfs)
        |
        +--> /var/lib/odoo        <- .Values.userspace.appData          (JuiceFS)
        +--> /mnt/extra-addons    <- .Values.userspace.appData/extra-addons
        +--> /etc/odoo            <- Secret <release>-config (odoo.conf, init.py)
        +--> /tmp                 <- emptyDir
        |
        +--> Olares system PostgreSQL (middleware), database odoo_<owner>_odoo
        |
CronJob odoo-backup (daily 03:00)
        +--> pg_dump -Fc -> .Values.userspace.appData/backups, 14-day retention
```

## Components

- **Deployment** named after the release (`odoo`), one replica, `Recreate` so a
  single writer owns the filestore and rolling hostPath updates are avoided.
  `spec.replicas` is wired to `.Values.workloads.odoo.replicaCount` so Olares
  install/suspend/resume works.
- **Service** `odoo` on port 8069; the entrance host is `odoo`.
- **Secret** `<release>-config` holds `DB_PASSWORD`, `ADMIN_LOGIN`,
  `ADMIN_PASSWORD`, a generated `MASTER_PASSWORD`, and the rendered `odoo.conf`
  and `init.py`. The database password is never placed in a ConfigMap.
- **init-permissions** runs as root with the trusted `beclab/` image and
  non-recursively chowns the app data root, `extra-addons` and `backups` to
  `1000:1000`.
- **init-odoo** runs as uid 1000 with the Odoo image. It waits for PostgreSQL,
  checks whether the `base` module is installed, initializes it on first run
  (`--init=base --without-demo=all`), then runs `odoo shell` with `init.py` to
  create the administrator account (first run only) and set
  `web.max_file_upload_size`, `web.base.url` and `web.base.url.freeze`.
- **odoo** runs as uid 1000 with a read-only root filesystem, `HOME` on the app
  data volume, `PYTHONDONTWRITEBYTECODE=1`, and `/tmp` as an emptyDir.
- **CronJob** `odoo-backup` dumps the database with `pg_dump -Fc` into
  `appData/backups` and deletes dumps older than 14 days. It is not part of
  `workloadReplicas` (it is not replica-controlled).
- **Middleware** `postgres` with user `odoo` and database `odoo`. The actual
  database name is injected as `.Values.postgres.databases.odoo` (e.g.
  `odoo_my_odoo`); never hardcode it.

## Key decisions

1. **Official image, not a custom build.** The upstream image is public and
   multi-arch, so anyone can install the chart without a private registry and
   nothing in the chart points back to a specific server.
2. **System PostgreSQL** instead of a bundled database. It is managed, backed
   up at the platform level, and avoids a second workload.
3. **uid/gid 1000 with a permissions initContainer.** Olares userspace volumes
   are owned by `1000:1000`. The upstream image's `odoo` user is not uid 1000,
   so the pod is forced to 1000 and mounts are prepared non-recursively.
4. **Admin credentials at install.** No default `admin/admin`. The first-run
   init sets the login and password; later restarts never overwrite a password
   the user has changed.
5. **Public entrance.** Odoo has its own login page, so the Olares entrance can
   be public. The database manager is disabled to avoid exposing DB operations.
6. **No AI integration.** Odoo Community 20 has no AI feature or configurable
   OpenAI-compatible base URL. Odoo AI is an Enterprise/SaaS feature. If a
   third-party AI addon is added later, wire its base URL to the Olares Router
   at that time.
7. **`apiTimeout: 0`** so large uploads/downloads are not cut at 15 seconds by
   the entrance proxy, plus `web.max_file_upload_size` set to 2 GiB.

## Storage and persistence semantics

- `appData` is `Data/odoo` (JuiceFS, backed up, cross-node). It is retained on a
  normal uninstall and cleared only with `market uninstall --delete-data`.
- The Odoo filestore lives at `Data/odoo/filestore/<dbname>/`; sessions at
  `Data/odoo/sessions`; custom addons at `Data/odoo/extra-addons`.
- Database dumps live at `Data/odoo/backups/`.
- The middleware database is managed by Olares. Its lifetime on uninstall is
  decided by the platform; the daily dump is the safety net.

## Backup and restore

Backups are automatic. To force one:

```bash
olares-cli cluster job list -n odoo-<owner>
# or trigger the cronjob manually with your Kubernetes tooling
```

Restore (manual, admin operation):

1. Take a fresh backup of the current state.
2. Locate the desired dump in `Data/odoo/backups/`.
3. Read the database connection details from `/etc/odoo/odoo.conf` inside the
   app pod (or from the `<release>-config` Secret).
4. Stop write traffic (for example by stopping the app) and run
   `pg_restore -h <host> -U <user> -d <db> -Fc <dump>` with `PGPASSWORD`.
5. Start the app and verify the login and attachments.

## Upgrade runbook

### Chart / metadata / image change

1. Edit `odoo/` files.
2. Bump `Chart.yaml` `version` and `OlaresManifest.yaml` `metadata.version`
   together (patch bump by default).
3. `olares-cli chart lint ./odoo`.
4. `olares-cli chart package ./odoo -o dist`.
5. `olares-cli market upload dist/odoo-<new>.tgz`.
6. `olares-cli market upgrade odoo -s upload --version <new> --watch`.
7. Verify the login page, admin login, an attachment upload/download, and that
   the filestore and backups are still present.

### Odoo version change

1. Read the Odoo release notes for the target version.
2. Update `values.yaml` `image.tag`, `Chart.yaml` `appVersion`, and
   `OlaresManifest.yaml` `spec.versionName`.
3. Take a database dump first.
4. Bump the chart version and follow the chart upgrade steps.
5. If modules changed, run `odoo -u all` once (for example by temporarily
   overriding the init command) and then return to the normal command.

### Major version (e.g. 20 -> 21)

Odoo major upgrades are not a simple image swap. Follow Odoo's official upgrade
path / OpenUpgrade, keep a dump, and test on a copy before touching the
production database.

## Testing checklist

- [ ] `olares-cli chart lint ./odoo` passes.
- [ ] Pod reaches `Running` with `odoo` 1/1 ready.
- [ ] Login page loads at the app URL.
- [ ] Admin login with the install-provided credentials succeeds.
- [ ] Upload and download a file (attachment).
- [ ] Restart the pod: data and login persist.
- [ ] Upgrade the chart: data, filestore and backups persist.
- [ ] `Data/odoo/backups` contains a dump after the CronJob runs.

## Known limitations / future work

- `workers = 0` (single threaded process). Fine for small teams; scaling to
  multiple workers needs the websocket/longpolling port and sticky proxying,
  which this chart does not expose yet.
- A single Odoo database per install; the database manager is disabled.
- Restore is a manual admin procedure; no in-app restore button.
- No automated tests or CI yet. A GitHub Actions workflow that runs
  `olares-cli chart lint` and packages the chart on tags would help.
- Odoo Enterprise modules are not included; they can be mounted under
  `Data/odoo/extra-addons` if licensed separately.

## File map

```
README.md                 user-facing install/upgrade/backup docs
PLAN-odoo.md              this file
LICENSE                   MIT for the chart
icon.png                  official Odoo 512x512 icon
odoo/Chart.yaml           chart metadata
odoo/values.yaml          image, replica and backup defaults
odoo/OlaresManifest.yaml  Olares app manifest and listing metadata
odoo/templates/           deployment, service, secret, backup cronjob, helpers
```

## Operational commands

```bash
olares-cli profile list
olares-cli market status odoo -s upload
olares-cli cluster pod list -n odoo-<owner>
olares-cli cluster container logs odoo-<owner>/<pod>/odoo
olares-cli settings apps list
```

## Change log

| Chart | App | Date | Notes |
| --- | --- | --- | --- |
| 1.0.2 | 20.0-20261123 | 2026-12-01 | Hide the `mysubscription` Database section (`mysubscription.database=False`) so the My Subscription page does not call the blocked `/web/database/list` route |
| 1.0.1 | 20.0-20261123 | 2026-12-01 | Use Odoo 20 `set_int`/`set_str`/`set_bool` parameter API; drop deprecated `without_demo=all`; recover admin account if a first-run init left the default login |
| 1.0.0 | 20.0-20261123 | 2026-12-01 | Initial self-hosted Odoo Community 20 chart |
