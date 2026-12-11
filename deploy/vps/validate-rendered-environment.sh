#!/usr/bin/env sh
set -eu

fail() {
  echo "Rendered environment validation failed: $*" >&2
  exit 1
}

[ "$#" -eq 2 ] || fail "usage: validate-rendered-environment.sh CONFIG_DIRECTORY development|production"
config_directory=$1
environment=$2
case "$environment" in development|production) ;; *) fail "invalid environment: $environment" ;; esac
[ -d "$config_directory" ] && [ ! -L "$config_directory" ] \
  || fail "configuration directory is invalid: $config_directory"

for name in deploy.conf idnest.conf auth.conf admin.conf idnest.env auth-app.env admin-app.env; do
  [ -f "$config_directory/$name" ] && [ ! -L "$config_directory/$name" ] \
    || fail "required file is missing: $config_directory/$name"
done

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
if [ -x "$SCRIPT_DIR/validate-app-env.sh" ]; then
  app_validator=$SCRIPT_DIR/validate-app-env.sh
elif [ -x /usr/local/sbin/validate-idnest-app-env ]; then
  app_validator=/usr/local/sbin/validate-idnest-app-env
else
  fail "application environment validator is unavailable"
fi

"$app_validator" "$config_directory/idnest.env" identity >/dev/null
"$app_validator" "$config_directory/auth-app.env" auth >/dev/null
"$app_validator" "$config_directory/admin-app.env" admin >/dev/null

dotenv_value() {
  awk -v wanted="$2" '
    /^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=/ {
      key = $0
      sub(/^[[:space:]]*/, "", key)
      sub(/[[:space:]]*=.*/, "", key)
      if (key == wanted) {
        value = $0
        sub(/^[^=]*=/, "", value)
        sub(/^[[:space:]]*/, "", value)
        sub(/[[:space:]]*$/, "", value)
        if (value ~ /^".*"$/ || value ~ /^\047.*\047$/) {
          value = substr(value, 2, length(value) - 2)
        }
        print value
        exit
      }
    }
  ' "$1"
}

assert_equal() {
  actual=$1 expected=$2 description=$3
  [ "$actual" = "$expected" ] || fail "$description must be '$expected', found '${actual:-unset}'"
}

for name in deploy.conf idnest.conf auth.conf admin.conf; do
  assert_equal "$(dotenv_value "$config_directory/$name" IDNEST_ENVIRONMENT)" \
    "$environment" "$name IDNEST_ENVIRONMENT"
done

runtime_network=$(dotenv_value "$config_directory/idnest.conf" IDNEST_RUNTIME_NETWORK)
assert_equal "$(dotenv_value "$config_directory/auth.conf" RUNTIME_NETWORK)" \
  "$runtime_network" "auth.conf RUNTIME_NETWORK"
assert_equal "$(dotenv_value "$config_directory/admin.conf" RUNTIME_NETWORK)" \
  "$runtime_network" "admin.conf RUNTIME_NETWORK"

auth_origin=$(dotenv_value "$config_directory/auth.conf" PUBLIC_HEALTH_URL)
auth_origin=${auth_origin%/health}
admin_origin=$(dotenv_value "$config_directory/admin.conf" PUBLIC_HEALTH_URL)
admin_origin=${admin_origin%/health}
hydra_origin=$(dotenv_value "$config_directory/idnest.conf" HYDRA_PUBLIC_HEALTH_URL)
hydra_origin=${hydra_origin%/health/ready}
kratos_origin=$(dotenv_value "$config_directory/idnest.conf" KRATOS_PUBLIC_HEALTH_URL)
kratos_origin=${kratos_origin%/health/ready}

assert_equal "$(dotenv_value "$config_directory/idnest.env" AUTH_URL)" "$auth_origin" "identity AUTH_URL"
assert_equal "$(dotenv_value "$config_directory/idnest.env" HYDRA_URLS_SELF_ISSUER)" "$hydra_origin/" \
  "identity Hydra issuer"
assert_equal "$(dotenv_value "$config_directory/idnest.env" KRATOS_SERVE_PUBLIC_BASE_URL)" "$kratos_origin" \
  "identity Kratos public URL"
assert_equal "$(dotenv_value "$config_directory/auth-app.env" AUTH_BASE_URL)" "$auth_origin" \
  "auth application public URL"
assert_equal "$(dotenv_value "$config_directory/auth-app.env" ADMIN_PUBLIC_ORIGIN)" "$admin_origin" \
  "auth application Admin origin"
assert_equal "$(dotenv_value "$config_directory/admin-app.env" ADMIN_PUBLIC_ORIGIN)" "$admin_origin" \
  "admin application public URL"
assert_equal "$(dotenv_value "$config_directory/admin-app.env" ADMIN_OIDC_AUTHORITY)" "$hydra_origin/" \
  "admin application Hydra authority"

if [ "$environment" = production ]; then
  expected_hydra_database=hydra_prod
  expected_kratos_database=kratos_prod
  expected_authz_database=authz_prod
else
  expected_hydra_database=hydra
  expected_kratos_database=kratos
  expected_authz_database=authz
fi
case "$(dotenv_value "$config_directory/idnest.env" HYDRA_DSN)" in */$expected_hydra_database\?*) ;; *) fail "HYDRA_DSN must select $expected_hydra_database" ;; esac
case "$(dotenv_value "$config_directory/idnest.env" KRATOS_DSN)" in */$expected_kratos_database\?*) ;; *) fail "KRATOS_DSN must select $expected_kratos_database" ;; esac
case "$(dotenv_value "$config_directory/auth-app.env" AUTHZ_DATABASE_URL)" in */$expected_authz_database\?*) ;; *) fail "AUTHZ_DATABASE_URL must select $expected_authz_database" ;; esac

if [ "$environment" = production ]; then
  assert_equal "$(dotenv_value "$config_directory/deploy.conf" SKIP_PUBLIC_HEALTH_CHECK)" false \
    "production public health policy"
  assert_equal "$(dotenv_value "$config_directory/auth.conf" REQUIRE_BACKUP_HOOK)" true \
    "production Auth backup policy"
  assert_equal "$(dotenv_value "$config_directory/admin.conf" REQUIRE_BACKUP_HOOK)" true \
    "production Admin backup policy"
  assert_equal "$(dotenv_value "$config_directory/auth-app.env" CONSENT_GATE_MODE)" enforce \
    "production consent policy"
  assert_equal "$(dotenv_value "$config_directory/auth-app.env" AUTH_STRICT_UNMAPPED_CLIENTS)" true \
    "production unmapped-client policy"
  validate_production_dsn_transport() {
    dsn=$1
    case "$dsn" in
      *sslmode=require*|*sslmode=verify-full*) return 0 ;;
      *sslmode=disable*) ;;
      *) fail "production PostgreSQL DSNs must declare an accepted sslmode" ;;
    esac

    authority=${dsn#*://}
    authority=${authority%%/*}
    host_port=${authority##*@}
    host=${host_port%%:*}
    case "$host" in
      10.*|127.*|192.168.*|localhost|host.docker.internal|fc*|fd*|\[fc*|\[fd*) return 0 ;;
      172.*)
        second_octet=${host#172.}
        second_octet=${second_octet%%.*}
        case "$second_octet" in
          ''|*[!0-9]*) ;;
          *) [ "$second_octet" -ge 16 ] && [ "$second_octet" -le 31 ] && return 0 ;;
        esac
        ;;
    esac
    fail "production may disable PostgreSQL TLS only for a private-network database address"
  }

  for dsn in \
    "$(dotenv_value "$config_directory/idnest.env" HYDRA_DSN)" \
    "$(dotenv_value "$config_directory/idnest.env" KRATOS_DSN)" \
    "$(dotenv_value "$config_directory/auth-app.env" AUTHZ_DATABASE_URL)"; do
    validate_production_dsn_transport "$dsn"
  done
fi

echo "Rendered $environment environment validation passed."
