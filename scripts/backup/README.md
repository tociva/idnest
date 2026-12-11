# Production database backups

These scripts implement the production pre-deployment backup contract without
coupling it to VPS provisioning.

The hook creates PostgreSQL custom-format dumps for `hydra_prod`,
`kratos_prod`, and `authz_prod`, verifies each archive with `pg_restore`, writes
SHA-256 checksums and non-secret metadata, and only then allows deployment to
continue. DSNs are read from the root-owned rendered files under `/etc/idnest`
and are never printed or passed as command-line arguments.

## Install on the production VPS

From the repository root on a trusted workstation:

```bash
rsync -a scripts/backup/ root@ssh-tociva-prod.tociva.com:/root/idnest-backup-scripts/

ssh root@ssh-tociva-prod.tociva.com \
  '/root/idnest-backup-scripts/install-idnest-production-backup.sh'
```

The installer creates:

```text
/etc/idnest/pre-deploy-backup
/etc/idnest/backup.conf
/usr/local/sbin/verify-idnest-backup
```

It also creates the backup directory and pre-pulls the PostgreSQL client image
so deployment-time backup does not depend on pulling a new image.

## Configure

Review the root-owned configuration:

```bash
ssh root@ssh-tociva-prod.tociva.com
sudoedit /etc/idnest/backup.conf
```

`BACKUP_ROOT` should preferably be a separately mounted or replicated volume.
For off-host storage, install a separate executable uploader and set:

```text
POST_BACKUP_HOOK=/usr/local/sbin/idnest-backup-upload
REQUIRE_POST_BACKUP_HOOK=true
```

The uploader receives the completed backup directory as its only argument. A
non-zero result stops the deployment while preserving the local backup.

## Test before deployment

Create a manual backup using the same interface as the release deployer:

```bash
/etc/idnest/pre-deploy-backup all manual production
```

Then verify it independently:

```bash
verify-idnest-backup /var/backups/idnest/BACKUP_DIRECTORY
```

Perform and document a restore drill before relying on the hook for production
recovery. The scripts intentionally do not automate destructive restoration.
