# Direct VPS deployment

This runbook provisions and deploys Idnest to an existing Ubuntu ARM64 VPS.
The same workflow supports `development` and `production`; the selected
protected environment source controls hostnames, runtime policy, networks,
ports, database connections, resource limits, and secrets.

The stack contains:

- Ory Hydra and Ory Kratos;
- the Auth backend and frontend image;
- the Admin backend and frontend image;
- an external PostgreSQL database for each of Hydra, Kratos, and Authz.

The scripts do not create a cloud VPS, an external PostgreSQL service, DNS, or
Cloudflare resources. They install software and Idnest configuration on an
existing host. Public ECR images are pulled anonymously.

## Environment isolation

Use a separate VPS for each environment. The installation uses fixed paths
(`/opt/idnest`, `/etc/idnest`, and `/var/lib/idnest`) and fixed container names,
so development and production must not share a host.

| Service | Development URL | Production URL | VPS origin |
| --- | --- | --- | --- |
| Auth | https://auth-dev.idnest.cloud | https://auth.idnest.cloud | http://127.0.0.1:8444 |
| Admin | https://admin-dev.idnest.cloud | https://admin.idnest.cloud | http://127.0.0.1:8445 |
| Hydra | https://hydra-dev.idnest.cloud | https://hydra.idnest.cloud | http://127.0.0.1:8446 |
| Kratos | https://kratos-dev.idnest.cloud | https://kratos.idnest.cloud | http://127.0.0.1:8447 |

Cloudflare Tunnel development route reference:

| Subdomain | Domain | Service URL |
| --- | --- | --- |
| auth-dev | idnest.cloud | http://127.0.0.1:8444 |
| admin-dev | idnest.cloud | http://127.0.0.1:8445 |
| hydra-dev | idnest.cloud | http://127.0.0.1:8446 |
| kratos-dev | idnest.cloud | http://127.0.0.1:8447 |

Hydra admin port 4445, Kratos admin port 4434, PostgreSQL, and the Docker
socket must never be publicly reachable.

## Prerequisites

- a trusted workstation with Node.js, SSH, and rsync;
- an existing Ubuntu 24.04 ARM64 VPS with an SSH user that can run `sudo`;
- reachable PostgreSQL databases for Hydra, Kratos, and Authz;
- published Auth and Admin images with the same semantic version;
- DNS or tunnel routes for the four public origins;
- an executable `/etc/idnest/pre-deploy-backup` hook for production.

The database roles and databases must exist before the first deployment.
Schema tables and initial reference data are created by the deployment
migrations.

## 1. Create the protected environment source

From the repository root:

```bash
./deploy/tools/create-environment-env.sh development
./deploy/tools/create-environment-env.sh production
```

This creates or reconciles:

```text
tmp/development.env
tmp/production.env
```

The command generates missing secrets once and preserves existing values on
later runs. It never rotates an existing secret implicitly. Both files must
remain uncommitted and mode `0600`.

Edit the selected source and replace every `replace-with-*` value:

```bash
vi tmp/development.env
# or
vi tmp/production.env
```

Do not reuse database passwords, OAuth credentials, application secrets, or
delegation signing keys between environments.

Import an Apple PKCS#8 key without printing it:

```bash
./deploy/tools/update-environment-apple-key.sh \
  development /secure/path/AuthKey_KEYID.p8
```

## 2. Validate and render

```bash
./deploy/tools/validate-environment.sh development
./deploy/tools/render-environment.sh development
```

For production:

```bash
./deploy/tools/validate-environment.sh production
./deploy/tools/render-environment.sh production
```

Rendering writes seven protected files under
`tmp/rendered/<environment>/`:

```text
deploy.conf
idnest.conf
auth.conf
admin.conf
idnest.env
auth-app.env
admin-app.env
```

Production validation requires HTTPS public origins, explicit PostgreSQL
transport settings, enforced consent, strict handling of unmapped clients,
public health checks, and the backup-hook policy. PostgreSQL TLS may be disabled
only for a private-network address. It rejects development hostnames and
placeholder values.

Existing hosts configured by the former development-only workflow must be
rendered and provisioned once with the new environment bundle. The release
command intentionally refuses older configuration that has no explicit
`IDNEST_ENVIRONMENT` marker.

## 3. Prepare external PostgreSQL

Create three production databases with separate least-privilege roles and
matching schemas:

```text
authz_prod   / authz_prod_user   / authz_prod
hydra_prod   / hydra_prod_user   / hydra_prod
kratos_prod  / kratos_prod_user  / kratos_prod
```

Provision these extensions in the Hydra and Kratos databases:

```text
pgcrypto
uuid-ossp
pg_trgm
citext
pg_stat_statements
```

Authz migrations create and use `pgcrypto`; ensure the migration role is
allowed to create it or provision it ahead of time.

Set their URLs in `HYDRA_DSN`, `KRATOS_DSN`, and `AUTHZ_DATABASE_URL`.
Production DSNs should use `sslmode=require` or `sslmode=verify-full`. A
database that does not support TLS may use `sslmode=disable` only when its host
is an RFC 1918, loopback, or private container-gateway address.

The first release deployment runs:

1. Hydra migrations;
2. Kratos migrations;
3. Authz schema migrations and initial reference-data inserts;
4. Admin OAuth-client provisioning.

## 4. Provision an existing VPS

The workstation orchestrator validates local files, checks the remote
architecture, uploads only required assets, optionally installs Docker,
bootstraps the host, and installs root-owned configuration. It does not manage
backups or deploy a release.

Start with a dry run:

```bash
./deploy/vps/provision-host.sh \
  --environment development \
  --host deploy@vps-dev.idnest.cloud \
  --dry-run
```

Then provision the host:

```bash
./deploy/vps/provision-host.sh \
  --environment development \
  --host deploy@vps-dev.idnest.cloud
```

Production uses the same command with a different environment and host:

```bash
./deploy/vps/provision-host.sh \
  --environment production \
  --host deploy@vps.idnest.cloud \
  --confirm-production
```

Useful options:

```text
--port PORT
--rendered-directory DIRECTORY
--confirm-production
--skip-docker-install
--dry-run
```

SSH host-key verification and batch authentication are mandatory. The script
does not accept passwords on the command line.

## Manual host bootstrap

If workstation-driven provisioning is not appropriate, upload the repository
assets and rendered directory through an approved channel, then run on the VPS:

```bash
sudo ./deploy/vps/install-docker-ubuntu.sh

sudo ./deploy/vps/bootstrap-idnest-host.sh \
  --environment production \
  --config-directory "$HOME/idnest-bootstrap-production/rendered" \
  --repo-root "$HOME/idnest-bootstrap-production"
```

Bootstrap is idempotent. It refreshes tracked Compose, deployment, and Kratos
assets, but only installs runtime configuration supplied through the explicit
rendered directory.

## 5. Configure the production backup hook

Backup configuration is an independent infrastructure/operations step. The
VPS provisioner does not upload, replace, or validate backup software.

Production deployment refuses to begin migrations unless this file exists and
is executable:

```text
/etc/idnest/pre-deploy-backup
```

Install the repository's production backup package independently from host
provisioning:

```bash
rsync -a scripts/backup/ root@ssh-tociva-prod.tociva.com:/root/idnest-backup-scripts/
ssh root@ssh-tociva-prod.tociva.com \
  '/root/idnest-backup-scripts/install-idnest-production-backup.sh'
```

Review `/etc/idnest/backup.conf`, configure off-host replication when required,
and successfully run `/etc/idnest/pre-deploy-backup all manual production`
before the first release. See [../../scripts/backup/README.md](../../scripts/backup/README.md).

The hook receives:

```text
COMPONENT VERSION ENVIRONMENT
```

It must return success only after a restorable backup or provider snapshot has
completed. The hook runs before Hydra, Kratos, or Authz migrations.

## 6. Configure public routing

Publish only the four loopback service origins. With Cloudflare Tunnel, create
the equivalent routes for the selected environment. Do not place a separate
Cloudflare Access challenge in front of OAuth, OIDC, logout, callback, or
Kratos self-service routes without end-to-end protocol testing.

Verify the local origins on the VPS:

```bash
curl --fail http://127.0.0.1:8444/health
curl --fail http://127.0.0.1:8445/health
curl --fail http://127.0.0.1:8446/health/ready
curl --fail http://127.0.0.1:8447/health/ready
```

Then verify the four public URLs. Production does not allow public health
checks to be disabled.

## Deploy, update, or roll back

After initial provisioning, deploy directly on the VPS:

```bash
sudo deploy-idnest-version 1.4.0 all
sudo deploy-idnest-version 1.4.1 auth
sudo deploy-idnest-version 1.4.1 admin
```

Rollback uses the same command with an older image version:

```bash
sudo deploy-idnest-version 1.4.0 all
```

Application readiness failure restores the previous application image.
Database migrations are forward-only and are not reversed by an image
rollback. Review migration backward compatibility before rolling back.

## Verify state and logs

```bash
sudo docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
sudo cat /var/lib/idnest/active.env
sudo ls -1 /var/lib/idnest/releases

sudo docker logs --tail 100 idnest-hydra
sudo docker logs --tail 100 idnest-kratos
```

Application logs:

```bash
sudo docker compose \
  --file /opt/idnest/auth/compose.yaml \
  --env-file /opt/idnest/auth/release.env \
  logs --tail 100 auth

sudo docker compose \
  --file /opt/idnest/admin/compose.yaml \
  --env-file /opt/idnest/admin/release.env \
  logs --tail 100 admin
```

## Reboot persistence

Docker and containerd are enabled through systemd. Every Idnest service uses
`restart: unless-stopped`. Verify one controlled reboot before production
cutover and repeat all loopback and public health checks afterward.

## Updating deployment assets

When Compose files, host scripts, or Kratos configuration change, rerun the
provisioner, review the installed assets, and then run the separate deployment
command for the desired version. Runtime secrets are replaced only by an
explicitly rendered and supplied environment directory.

## Cloud infrastructure

The Terraform under `deploy/terraform/aws-development` manages shared image
build infrastructure only: ECR Public repositories and the GitHub build role.
It does not create VPS instances, PostgreSQL, DNS, firewalls, or Cloudflare
routes. Provider-specific infrastructure-as-code should remain a separate
layer that supplies an existing SSH target to this provider-neutral runbook.
