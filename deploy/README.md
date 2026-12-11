# Image delivery

Idnest has two delivery stages:

1. GitHub Actions builds, scans, smoke-tests, and publishes public ARM64 images.
2. An operator runs a local script on the VPS to deploy a published version.

There is no cluster deployment workflow, GitHub-to-VPS SSH path, signed release
queue, or Kubernetes chart in this repository.

## Build and publish

`.github/workflows/build-application-image.yml` accepts:

- `component`: `auth`, `admin`, or `all`
- `release`: `patch`, `minor`, or `major`

The operator may select any repository branch when dispatching the workflow.
The selected ref is checked out, validated, and recorded in the image metadata;
there is no hardcoded release branch.

The release version is calculated from the root `package.json`. For example,
`patch` changes `0.1.0` to `0.1.1`, `minor` to `0.2.0`, and `major` to `1.0.0`.
The workflow updates and commits `package.json` to the selected branch only
after every selected image passes its build, scan, and smoke test.

For `all`, auth and admin are built in parallel and neither final version tag is
published unless both candidates pass. Published tags use the calculated
version, such as `auth-v0.1.1` and `admin-v0.1.1`. Images contain the matching
backend and frontend together.

The workflows use only the `ecr-build` GitHub Environment:

- `AWS_ACCOUNT_ID`
- `AWS_BUILD_ROLE_ARN`
- `ECR_PUBLIC_REGION`
- `ECR_PUBLIC_REGISTRY`
- `AUTH_ECR_REPOSITORY`
- `ADMIN_ECR_REPOSITORY`
- `BUILDER_ECR_REPOSITORY`

After applying a reviewed Terraform plan, synchronize those non-secret values:

```bash
./deploy/tools/sync-ecr-build-github.sh
```

## Environment-driven VPS deployment and rollback

Create, validate, and render the selected protected environment on a trusted
workstation:

```bash
./deploy/tools/create-environment-env.sh development
./deploy/tools/validate-environment.sh development
./deploy/tools/render-environment.sh development
```

Use `production` for the production source and rendered files. Development and
production must use separate VPS hosts and independent secrets.

The provider-neutral provisioner installs Docker, Idnest host assets, and the
selected configuration on an existing Ubuntu ARM64 host. It does not configure
backups or deploy a release:

```bash
./deploy/vps/provision-host.sh \
  --environment development \
  --host deploy@vps-dev.idnest.cloud
```

Configure the production backup mechanism independently. After provisioning
and backup setup, the VPS pulls public ECR images anonymously and deploys both
applications with:

```bash
sudo deploy-idnest-version 1.4.0 all
```

Deploy only one component by passing `auth` or `admin`. Rollback uses the same
command with an older published version:

```bash
sudo deploy-idnest-version 1.3.0 all
```

The script resolves each tag to an immutable digest before starting it, runs
identity and authorization migrations, provisions the admin OAuth client when
needed, checks container/loopback/public health, and records the deployed
environment and digests under `/var/lib/idnest`. Production requires a
successful pre-deployment backup hook before any migration. If an application
fails readiness, its prior image is restored. Database migrations are
forward-only and are not reversed by an image rollback.

See [vps/README.md](vps/README.md) for host setup and [OPERATIONS.md](OPERATIONS.md)
for the end-to-end operator checklist.
