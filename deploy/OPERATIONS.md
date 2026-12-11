# Build and VPS operations

## 1. Provision build infrastructure

Authenticate AWS, copy the Terraform variable example, review the plan, and
apply it as described in [terraform/aws-development/README.md](terraform/aws-development/README.md).
Then update only the `ecr-build` GitHub Environment:

```bash
./deploy/tools/sync-ecr-build-github.sh
```

The sync script never changes deployment environments or secrets.

## 2. Publish images

```bash
gh workflow run build-application-image.yml \
  --repo tociva/idnest \
  --ref BRANCH_NAME \
  -f component=all \
  -f release=patch
```

The selected branch must contain the current workflow and delivery scripts.
Choose `patch`, `minor`, or `major`; the workflow derives the next version from
the selected branch's root `package.json` and commits it after the selected
images pass. The separate builder workflow is manual-only. Application builds
still create the required builder image automatically when it is missing.

## 3. Prepare environment runtime values

Create or reconcile the protected runtime source for the selected environment
on a trusted workstation:

```bash
./deploy/tools/create-environment-env.sh development
# or
./deploy/tools/create-environment-env.sh production
```

`tmp/development.env` and `tmp/production.env` share one schema but contain
different URLs, credentials, secrets, and runtime policy. AWS roles and VPS SSH
coordinates are deliberately not part of them. To import or replace the Apple
PKCS#8 `.p8` private key without printing it, pass the selected source path:

```bash
./deploy/tools/update-environment-apple-key.sh \
  development /secure/path/AuthKey_KEYID.p8
```

The helper validates the key, stores `APPLE_PRIVATE_KEY` as a safe single-line
value, and atomically protects the source with mode `0600`. Replace the
remaining placeholders, validate the source, and render the seven files
required by the host:

```bash
./deploy/tools/validate-environment.sh development
./deploy/tools/render-environment.sh development

# Production uses the same workflow:
./deploy/tools/validate-environment.sh production
./deploy/tools/render-environment.sh production
```

Treat the source and all seven rendered files as protected configuration. Do not
commit or print them.

## 4. Bootstrap the VPS

For a fresh Ubuntu ARM64 host, follow [vps/README.md](vps/README.md). The
provider-neutral orchestrator installs Docker when required, uploads a
restricted asset set, and installs the selected environment. It does not
configure backups or deploy a release:

```bash
./deploy/vps/provision-host.sh \
  --environment development \
  --host deploy@vps-dev.idnest.cloud
```

Production uses a separate VPS and `--environment production`. Installed
configuration is root-owned mode `0600`. Configure external PostgreSQL and the
public routes independently. Install an executable
`/etc/idnest/pre-deploy-backup` through the database backup operating procedure
before running the separate release deployment command. The repository backup
package and installation steps are documented in
[../scripts/backup/README.md](../scripts/backup/README.md).

## 5. Deploy or roll back

```bash
sudo deploy-idnest-version 1.4.0 all
sudo deploy-idnest-version 1.3.0 all  # rollback
```

Use `auth` or `admin` instead of `all` for a component-only release. A failed
application readiness check restores the previously active application image.
Identity and database migrations are forward-only.

## 6. Validate repository contracts

```bash
pnpm test:deploy
terraform -chdir=deploy/terraform/aws-development validate
```
