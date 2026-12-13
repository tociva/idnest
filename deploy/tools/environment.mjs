#!/usr/bin/env node

import {
  chmodSync,
  existsSync,
  mkdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { dirname, resolve } from "node:path";
import { createPrivateKey, generateKeyPairSync, randomBytes } from "node:crypto";

const environments = new Set(["development", "production"]);

const sourceKeys = [
  "IDNEST_ENVIRONMENT",
  "AUTH_PUBLIC_URL",
  "ADMIN_PUBLIC_URL",
  "HYDRA_PUBLIC_URL",
  "KRATOS_PUBLIC_URL",
  "KRATOS_COOKIES_DOMAIN",
  "ECR_PUBLIC_REGISTRY",
  "AUTH_ECR_REPOSITORY",
  "ADMIN_ECR_REPOSITORY",
  "SKIP_PUBLIC_HEALTH_CHECK",
  "HYDRA_PUBLIC_HTTP_PORT",
  "HYDRA_ADMIN_HTTP_PORT",
  "KRATOS_PUBLIC_HTTP_PORT",
  "KRATOS_ADMIN_HTTP_PORT",
  "AUTH_HTTP_PORT",
  "ADMIN_HTTP_PORT",
  "APP_MEMORY_LIMIT",
  "APP_CPU_LIMIT",
  "HEALTH_TIMEOUT_SECONDS",
  "REQUIRE_BACKUP_HOOK",
  "DATABASE_MODE",
  "EDGE_MODE",
  "HYDRA_DSN",
  "HYDRA_SECRETS_SYSTEM",
  "KRATOS_DSN",
  "KRATOS_LOG_LEVEL",
  "KRATOS_TOTP_ISSUER",
  "KRATOS_CSRF_COOKIE_SECRET",
  "KRATOS_CIPHER_SECRET",
  "GOOGLE_CLIENT_ID",
  "GOOGLE_CLIENT_SECRET",
  "APPLE_CLIENT_ID",
  "APPLE_TEAM_ID",
  "APPLE_PRIVATE_KEY_ID",
  "APPLE_PRIVATE_KEY",
  "AUTHZ_DATABASE_URL",
  "CONSENT_GATE_MODE",
  "CONSENT_ACTION_SECRET",
  "AUTH_BRANDING_MODE",
  "AUTH_STRICT_UNMAPPED_CLIENTS",
  "AUTH_TRANSACTION_TTL_SECONDS",
  "AUTH_TRANSACTION_SECRET",
  "AUTH_AUDIT_HASH_SECRET",
  "DELEGATION_BROKER_AUDIENCE",
  "DELEGATION_GRANT_TTL_SECONDS",
  "DELEGATION_SIGNING_KEY_ID",
  "DELEGATION_SIGNING_PRIVATE_KEY_B64",
  "AUTH_ASSET_ALLOWED_ORIGINS",
  "ADMIN_BOOTSTRAP_EMAILS",
  "ADMIN_CSRF_SECRET",
  "ADMIN_OIDC_CLIENT_SECRET",
];

const optionalEmptyKeys = new Set([
  "APPLE_CLIENT_ID",
  "APPLE_TEAM_ID",
  "APPLE_PRIVATE_KEY_ID",
  "APPLE_PRIVATE_KEY",
]);

function fail(message) {
  process.stderr.write(`Idnest environment error: ${message}\n`);
  process.exit(1);
}

function requireEnvironment(value) {
  if (!environments.has(value)) {
    fail("environment must be development or production");
  }
  return value;
}

function hex(bytes) {
  return randomBytes(bytes).toString("hex");
}

function delegationPrivateKey() {
  const { privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const pem = privateKey.export({ type: "pkcs8", format: "pem" });
  return Buffer.from(pem, "utf8").toString("base64");
}

function assertDelegationPrivateKey(value) {
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(value)) {
    fail("DELEGATION_SIGNING_PRIVATE_KEY_B64 must be base64");
  }
  try {
    const pem = Buffer.from(value, "base64").toString("utf8");
    if (!pem.includes("-----BEGIN PRIVATE KEY-----")) throw new Error("not PKCS#8 PEM");
    const key = createPrivateKey(pem);
    if (key.asymmetricKeyType !== "ec" || key.asymmetricKeyDetails?.namedCurve !== "prime256v1") {
      throw new Error("not P-256");
    }
  } catch {
    fail("DELEGATION_SIGNING_PRIVATE_KEY_B64 must encode a PEM PKCS#8 P-256 private key");
  }
}

function defaults(environment) {
  const production = environment === "production";
  const suffix = production ? "" : "-dev";
  const sslmode = production ? "require" : "disable";
  const hydraDatabase = production ? "hydra_prod" : "hydra";
  const kratosDatabase = production ? "kratos_prod" : "kratos";
  const authzDatabase = production ? "authz_prod" : "authz";
  const hydraUser = production ? "hydra_prod_user" : "hydrau";
  const kratosUser = production ? "kratos_prod_user" : "kratosu";
  const authzUser = production ? "authz_prod_user" : "authzu";
  const hydraPassword = hex(24);
  const kratosPassword = hex(24);
  const authzPassword = hex(24);

  return {
    IDNEST_ENVIRONMENT: environment,
    AUTH_PUBLIC_URL: `https://auth${suffix}.idnest.cloud`,
    ADMIN_PUBLIC_URL: `https://admin${suffix}.idnest.cloud`,
    HYDRA_PUBLIC_URL: `https://hydra${suffix}.idnest.cloud`,
    KRATOS_PUBLIC_URL: `https://kratos${suffix}.idnest.cloud`,
    KRATOS_COOKIES_DOMAIN: ".idnest.cloud",
    ECR_PUBLIC_REGISTRY: "public.ecr.aws/replace-with-registry-alias",
    AUTH_ECR_REPOSITORY: "idnest/auth-app",
    ADMIN_ECR_REPOSITORY: "idnest/admin-app",
    SKIP_PUBLIC_HEALTH_CHECK: "false",
    HYDRA_PUBLIC_HTTP_PORT: "8446",
    HYDRA_ADMIN_HTTP_PORT: "4445",
    KRATOS_PUBLIC_HTTP_PORT: "8447",
    KRATOS_ADMIN_HTTP_PORT: "4434",
    AUTH_HTTP_PORT: "8444",
    ADMIN_HTTP_PORT: "8445",
    APP_MEMORY_LIMIT: "768m",
    APP_CPU_LIMIT: "1.0",
    HEALTH_TIMEOUT_SECONDS: "120",
    REQUIRE_BACKUP_HOOK: production ? "true" : "false",
    DATABASE_MODE: "external",
    EDGE_MODE: "external",
    HYDRA_DSN: `postgres://${hydraUser}:${hydraPassword}@replace-with-db-host:5432/${hydraDatabase}?sslmode=${sslmode}`,
    HYDRA_SECRETS_SYSTEM: hex(32),
    KRATOS_DSN: `postgres://${kratosUser}:${kratosPassword}@replace-with-db-host:5432/${kratosDatabase}?sslmode=${sslmode}`,
    KRATOS_LOG_LEVEL: production ? "warning" : "info",
    KRATOS_TOTP_ISSUER: production ? "Idnest" : "Idnest Development",
    KRATOS_CSRF_COOKIE_SECRET: hex(32),
    KRATOS_CIPHER_SECRET: hex(16),
    GOOGLE_CLIENT_ID: "replace-with-google-client-id",
    GOOGLE_CLIENT_SECRET: "replace-with-google-client-secret",
    APPLE_CLIENT_ID: "",
    APPLE_TEAM_ID: "",
    APPLE_PRIVATE_KEY_ID: "",
    APPLE_PRIVATE_KEY: "",
    AUTHZ_DATABASE_URL: `postgres://${authzUser}:${authzPassword}@replace-with-db-host:5432/${authzDatabase}?sslmode=${sslmode}`,
    CONSENT_GATE_MODE: production ? "enforce" : "observe",
    CONSENT_ACTION_SECRET: hex(32),
    AUTH_BRANDING_MODE: "enforce",
    AUTH_STRICT_UNMAPPED_CLIENTS: production ? "true" : "false",
    AUTH_TRANSACTION_TTL_SECONDS: "600",
    AUTH_TRANSACTION_SECRET: hex(32),
    AUTH_AUDIT_HASH_SECRET: hex(32),
    DELEGATION_BROKER_AUDIENCE: "urn:idnest:delegation",
    DELEGATION_GRANT_TTL_SECONDS: "60",
    DELEGATION_SIGNING_KEY_ID: `delegation-${environment}-1`,
    DELEGATION_SIGNING_PRIVATE_KEY_B64: delegationPrivateKey(),
    AUTH_ASSET_ALLOWED_ORIGINS: "https://assets.idnest.cloud",
    ADMIN_BOOTSTRAP_EMAILS: "replace-with-real-admin-email-address",
    ADMIN_CSRF_SECRET: hex(32),
    ADMIN_OIDC_CLIENT_SECRET: hex(32),
  };
}

function parseValue(value) {
  const trimmed = value.trim();
  if (
    trimmed.length >= 2 &&
    ((trimmed.startsWith("'") && trimmed.endsWith("'")) ||
      (trimmed.startsWith('"') && trimmed.endsWith('"')))
  ) {
    return trimmed.slice(1, -1);
  }
  return trimmed;
}

function parseEnv(file) {
  if (!existsSync(file)) fail(`environment file does not exist: ${file}`);
  const values = {};
  let lineNumber = 0;
  for (const line of readFileSync(file, "utf8").split(/\r?\n/)) {
    lineNumber += 1;
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const match = /^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/.exec(line);
    if (!match) fail(`${file}:${lineNumber} is not a KEY=value line`);
    const [, key, rawValue] = match;
    if (Object.hasOwn(values, key)) fail(`${file} contains duplicate key ${key}`);
    values[key] = parseValue(rawValue);
  }
  return values;
}

function sourceValue(value) {
  if (value === "") return "";
  if (/^[A-Za-z0-9_./:@?&=,+%-]+$/.test(value)) return value;
  if (!value.includes("'")) return `'${value}'`;
  fail("source values must not contain single quotes");
}

function serializeSource(values) {
  return `${sourceKeys.map((key) => `${key}=${sourceValue(values[key] ?? "")}`).join("\n")}\n`;
}

function assertBoolean(values, key) {
  if (!new Set(["true", "false"]).has(values[key])) fail(`${key} must be true or false`);
}

function assertUrl(values, key) {
  let parsed;
  try {
    parsed = new URL(values[key]);
  } catch {
    fail(`${key} must be a valid URL`);
  }
  if (parsed.protocol !== "https:") fail(`${key} must use HTTPS`);
  if (parsed.pathname !== "/" || parsed.search || parsed.hash) {
    fail(`${key} must be an origin without a path, query, or fragment`);
  }
  return parsed;
}

function isPrivateDatabaseHost(hostname) {
  const host = hostname.toLowerCase().replace(/^\[|\]$/g, "");
  if (host === "localhost" || host === "host.docker.internal" || host === "::1") return true;
  if (host.startsWith("fc") || host.startsWith("fd")) return true;
  const octets = host.split(".").map((value) => Number(value));
  if (octets.length !== 4 || octets.some((value) => !Number.isInteger(value) || value < 0 || value > 255)) {
    return false;
  }
  return (
    octets[0] === 10 ||
    octets[0] === 127 ||
    (octets[0] === 172 && octets[1] >= 16 && octets[1] <= 31) ||
    (octets[0] === 192 && octets[1] === 168)
  );
}

function assertPostgres(values, key, database, production) {
  let parsed;
  try {
    parsed = new URL(values[key]);
  } catch {
    fail(`${key} must be a valid PostgreSQL URL`);
  }
  if (!["postgres:", "postgresql:"].includes(parsed.protocol)) {
    fail(`${key} must use postgres:// or postgresql://`);
  }
  if (parsed.pathname.replace(/^\//, "") !== database) {
    fail(`${key} must select the ${database} database`);
  }
  const sslmode = parsed.searchParams.get("sslmode");
  if (!new Set(["disable", "require", "verify-full"]).has(sslmode)) {
    fail(`${key} must use sslmode=disable, sslmode=require, or sslmode=verify-full`);
  }
  if (production && sslmode === "disable" && !isPrivateDatabaseHost(parsed.hostname)) {
    fail(`${key} may disable TLS in production only for a private-network database address`);
  }
}

function assertInteger(values, key, minimum, maximum) {
  if (!/^\d+$/.test(values[key])) fail(`${key} must be an integer`);
  const number = Number(values[key]);
  if (number < minimum || number > maximum) {
    fail(`${key} must be between ${minimum} and ${maximum}`);
  }
}

function validateSource(environment, values) {
  const unknown = Object.keys(values).filter((key) => !sourceKeys.includes(key));
  if (unknown.length) fail(`unexpected source key(s): ${unknown.join(", ")}`);
  const missing = sourceKeys.filter((key) => !Object.hasOwn(values, key));
  if (missing.length) fail(`missing source key(s): ${missing.join(", ")}`);
  for (const key of sourceKeys) {
    const value = values[key];
    if (!optionalEmptyKeys.has(key) && value === "") fail(`${key} must not be empty`);
    if (/replace[-_]with[-_]|change[-_]?me|todo/i.test(value)) fail(`${key} contains a placeholder`);
    if (/[\r\n]/.test(value)) fail(`${key} must be a single-line value`);
    if (value.includes("'")) fail(`${key} must not contain a single quote`);
  }
  if (values.IDNEST_ENVIRONMENT !== environment) {
    fail(`IDNEST_ENVIRONMENT must be ${environment}`);
  }

  const production = environment === "production";
  const publicUrls = [
    assertUrl(values, "AUTH_PUBLIC_URL"),
    assertUrl(values, "ADMIN_PUBLIC_URL"),
    assertUrl(values, "HYDRA_PUBLIC_URL"),
    assertUrl(values, "KRATOS_PUBLIC_URL"),
  ];
  const hosts = publicUrls.map((url) => url.hostname);
  if (new Set(hosts).size !== hosts.length) fail("public service hostnames must be distinct");
  if (production && publicUrls.some((url) => /(^|[.-])dev([.-]|$)/i.test(url.hostname))) {
    fail("production public URLs must not use development hostnames");
  }

  if (!/^public\.ecr\.aws\/[a-z0-9][a-z0-9._-]*$/.test(values.ECR_PUBLIC_REGISTRY)) {
    fail("ECR_PUBLIC_REGISTRY must be a public.ecr.aws registry alias");
  }
  for (const key of ["AUTH_ECR_REPOSITORY", "ADMIN_ECR_REPOSITORY"]) {
    if (!/^[a-z0-9][a-z0-9._/-]*$/.test(values[key])) fail(`${key} is invalid`);
  }
  for (const key of ["SKIP_PUBLIC_HEALTH_CHECK", "REQUIRE_BACKUP_HOOK", "AUTH_STRICT_UNMAPPED_CLIENTS"]) {
    assertBoolean(values, key);
  }
  for (const key of [
    "HYDRA_PUBLIC_HTTP_PORT",
    "HYDRA_ADMIN_HTTP_PORT",
    "KRATOS_PUBLIC_HTTP_PORT",
    "KRATOS_ADMIN_HTTP_PORT",
    "AUTH_HTTP_PORT",
    "ADMIN_HTTP_PORT",
  ]) {
    assertInteger(values, key, 1, 65535);
  }
  assertInteger(values, "HEALTH_TIMEOUT_SECONDS", 10, 900);
  assertInteger(values, "AUTH_TRANSACTION_TTL_SECONDS", 60, 3600);
  assertInteger(values, "DELEGATION_GRANT_TTL_SECONDS", 1, 300);

  if (values.DATABASE_MODE !== "external") fail("DATABASE_MODE must currently be external");
  if (!new Set(["external", "cloudflare"]).has(values.EDGE_MODE)) {
    fail("EDGE_MODE must be external or cloudflare");
  }
  assertPostgres(values, "HYDRA_DSN", production ? "hydra_prod" : "hydra", production);
  assertPostgres(values, "KRATOS_DSN", production ? "kratos_prod" : "kratos", production);
  assertPostgres(values, "AUTHZ_DATABASE_URL", production ? "authz_prod" : "authz", production);

  if (values.HYDRA_SECRETS_SYSTEM.length < 32) fail("HYDRA_SECRETS_SYSTEM must contain at least 32 characters");
  if (values.KRATOS_CSRF_COOKIE_SECRET.length < 32) fail("KRATOS_CSRF_COOKIE_SECRET must contain at least 32 characters");
  if (values.KRATOS_CIPHER_SECRET.length !== 32) fail("KRATOS_CIPHER_SECRET must contain exactly 32 characters");
  for (const key of [
    "CONSENT_ACTION_SECRET",
    "AUTH_TRANSACTION_SECRET",
    "AUTH_AUDIT_HASH_SECRET",
    "ADMIN_CSRF_SECRET",
    "ADMIN_OIDC_CLIENT_SECRET",
  ]) {
    if (values[key].length < 32) fail(`${key} must contain at least 32 characters`);
  }
  assertDelegationPrivateKey(values.DELEGATION_SIGNING_PRIVATE_KEY_B64);

  const appleCount = ["APPLE_CLIENT_ID", "APPLE_TEAM_ID", "APPLE_PRIVATE_KEY_ID", "APPLE_PRIVATE_KEY"]
    .filter((key) => values[key] !== "").length;
  if (![0, 4].includes(appleCount)) fail("Apple login values must be all configured or all empty");

  if (!new Set(["observe", "enforce"]).has(values.CONSENT_GATE_MODE)) {
    fail("CONSENT_GATE_MODE must be observe or enforce");
  }
  if (!new Set(["trace", "debug", "info", "warning", "error", "fatal", "panic"]).has(values.KRATOS_LOG_LEVEL)) {
    fail("KRATOS_LOG_LEVEL is not supported by Kratos");
  }
  if (values.AUTH_BRANDING_MODE !== "enforce") fail("AUTH_BRANDING_MODE must be enforce");
  if (production) {
    if (values.CONSENT_GATE_MODE !== "enforce") fail("production requires CONSENT_GATE_MODE=enforce");
    if (values.AUTH_STRICT_UNMAPPED_CLIENTS !== "true") {
      fail("production requires AUTH_STRICT_UNMAPPED_CLIENTS=true");
    }
    if (values.REQUIRE_BACKUP_HOOK !== "true") fail("production requires REQUIRE_BACKUP_HOOK=true");
    if (values.SKIP_PUBLIC_HEALTH_CHECK !== "false") {
      fail("production requires SKIP_PUBLIC_HEALTH_CHECK=false");
    }
  }
}

function atomicWrite(file, content) {
  const directory = dirname(file);
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  const temporary = `${file}.tmp-${process.pid}-${randomBytes(6).toString("hex")}`;
  try {
    writeFileSync(temporary, content, { encoding: "utf8", mode: 0o600, flag: "wx" });
    chmodSync(temporary, 0o600);
    renameSync(temporary, file);
    chmodSync(file, 0o600);
  } finally {
    rmSync(temporary, { force: true });
  }
}

function create(environment, file) {
  const generated = defaults(environment);
  if (existsSync(file)) {
    const existing = parseEnv(file);
    if (
      Object.hasOwn(existing, "IDNEST_ENVIRONMENT") &&
      existing.IDNEST_ENVIRONMENT !== environment
    ) {
      fail(
        `refusing to reconcile ${file} as ${environment}; it declares ${existing.IDNEST_ENVIRONMENT}`,
      );
    }
    if (environment === "production" && !Object.hasOwn(existing, "IDNEST_ENVIRONMENT")) {
      fail("refusing to migrate an unlabelled existing file into production");
    }
    for (const key of sourceKeys) {
      if (Object.hasOwn(existing, key)) generated[key] = existing[key];
    }
    generated.IDNEST_ENVIRONMENT = environment;
  }
  atomicWrite(file, serializeSource(generated));
  process.stdout.write(`Reconciled protected ${environment} environment: ${file}\n`);
  process.stdout.write("Replace remaining placeholder values before validation or rendering.\n");
}

function origin(values, key) {
  return values[key].replace(/\/+$/, "");
}

function quoted(value) {
  if (value.includes("'")) fail("rendered values must not contain single quotes");
  return `'${value}'`;
}

function lines(entries, quoteValues = false) {
  return `${entries.map(([key, value]) => `${key}=${quoteValues ? quoted(value) : value}`).join("\n")}\n`;
}

function render(environment, values, outputDirectory) {
  validateSource(environment, values);
  const auth = origin(values, "AUTH_PUBLIC_URL");
  const admin = origin(values, "ADMIN_PUBLIC_URL");
  const hydra = origin(values, "HYDRA_PUBLIC_URL");
  const kratos = origin(values, "KRATOS_PUBLIC_URL");
  const runtimeNetwork = `idnest-runtime-${environment}`;

  const files = {
    "deploy.conf": lines([
      ["IDNEST_ENVIRONMENT", environment],
      ["ECR_PUBLIC_REGISTRY", values.ECR_PUBLIC_REGISTRY],
      ["AUTH_ECR_REPOSITORY", values.AUTH_ECR_REPOSITORY],
      ["ADMIN_ECR_REPOSITORY", values.ADMIN_ECR_REPOSITORY],
      ["SKIP_PUBLIC_HEALTH_CHECK", values.SKIP_PUBLIC_HEALTH_CHECK],
      ["DATABASE_MODE", values.DATABASE_MODE],
      ["EDGE_MODE", values.EDGE_MODE],
    ]),
    "idnest.conf": lines([
      ["IDNEST_ENVIRONMENT", environment],
      ["COMPOSE_PROJECT_NAME", `idnest-infra-${environment}`],
      ["IDNEST_RUNTIME_NETWORK", runtimeNetwork],
      ["HYDRA_PUBLIC_HEALTH_URL", `${hydra}/health/ready`],
      ["KRATOS_PUBLIC_HEALTH_URL", `${kratos}/health/ready`],
      ["HYDRA_PUBLIC_HTTP_PORT", values.HYDRA_PUBLIC_HTTP_PORT],
      ["HYDRA_ADMIN_HTTP_PORT", values.HYDRA_ADMIN_HTTP_PORT],
      ["KRATOS_PUBLIC_HTTP_PORT", values.KRATOS_PUBLIC_HTTP_PORT],
      ["KRATOS_ADMIN_HTTP_PORT", values.KRATOS_ADMIN_HTTP_PORT],
    ]),
    "auth.conf": lines([
      ["IDNEST_ENVIRONMENT", environment],
      ["COMPOSE_PROJECT_NAME", `idnest-auth-${environment}`],
      ["RUNTIME_NETWORK", runtimeNetwork],
      ["PUBLIC_HEALTH_URL", `${auth}/health`],
      ["AUTH_HTTP_PORT", values.AUTH_HTTP_PORT],
      ["APP_MEMORY_LIMIT", values.APP_MEMORY_LIMIT],
      ["APP_CPU_LIMIT", values.APP_CPU_LIMIT],
      ["HEALTH_TIMEOUT_SECONDS", values.HEALTH_TIMEOUT_SECONDS],
      ["REQUIRE_BACKUP_HOOK", values.REQUIRE_BACKUP_HOOK],
    ]),
    "admin.conf": lines([
      ["IDNEST_ENVIRONMENT", environment],
      ["COMPOSE_PROJECT_NAME", `idnest-admin-${environment}`],
      ["RUNTIME_NETWORK", runtimeNetwork],
      ["PUBLIC_HEALTH_URL", `${admin}/health`],
      ["ADMIN_HTTP_PORT", values.ADMIN_HTTP_PORT],
      ["APP_MEMORY_LIMIT", values.APP_MEMORY_LIMIT],
      ["APP_CPU_LIMIT", values.APP_CPU_LIMIT],
      ["HEALTH_TIMEOUT_SECONDS", values.HEALTH_TIMEOUT_SECONDS],
      ["REQUIRE_BACKUP_HOOK", values.REQUIRE_BACKUP_HOOK],
    ]),
    "idnest.env": lines([
      ["AUTH_URL", auth],
      ["HYDRA_CORS_ALLOWED_ORIGINS", hydra],
      ["KRATOS_CORS_ALLOWED_ORIGINS", auth],
      ["HYDRA_DSN", values.HYDRA_DSN],
      ["HYDRA_URLS_SELF_ISSUER", `${hydra}/`],
      ["HYDRA_URLS_CONSENT", `${auth}/oauth2/consent`],
      ["HYDRA_URLS_LOGIN", `${auth}/oauth2/login`],
      ["HYDRA_URLS_LOGOUT", `${auth}/logout`],
      ["HYDRA_URLS_POST_LOGOUT_REDIRECT", `${admin}/auth/logout`],
      ["HYDRA_URLS_ERROR", `${auth}/error`],
      ["HYDRA_SECRETS_SYSTEM", values.HYDRA_SECRETS_SYSTEM],
      ["KRATOS_DSN", values.KRATOS_DSN],
      ["KRATOS_SERVE_PUBLIC_BASE_URL", kratos],
      ["KRATOS_ADMIN_URL", "http://localhost:4434"],
      ["KRATOS_URLS_LOGOUT", `${hydra}/oauth2/sessions/logout`],
      ["KRATOS_COOKIES_DOMAIN", values.KRATOS_COOKIES_DOMAIN],
      ["KRATOS_LOG_LEVEL", values.KRATOS_LOG_LEVEL],
      ["KRATOS_TOTP_ISSUER", values.KRATOS_TOTP_ISSUER],
      ["KRATOS_CSRF_COOKIE_SECRET", values.KRATOS_CSRF_COOKIE_SECRET],
      ["KRATOS_CIPHER_SECRET", values.KRATOS_CIPHER_SECRET],
      ["GOOGLE_CLIENT_ID", values.GOOGLE_CLIENT_ID],
      ["GOOGLE_CLIENT_SECRET", values.GOOGLE_CLIENT_SECRET],
      ["APPLE_CLIENT_ID", values.APPLE_CLIENT_ID],
      ["APPLE_TEAM_ID", values.APPLE_TEAM_ID],
      ["APPLE_PRIVATE_KEY_ID", values.APPLE_PRIVATE_KEY_ID],
      ["APPLE_PRIVATE_KEY", values.APPLE_PRIVATE_KEY],
    ], true),
    "auth-app.env": lines([
      ["HYDRA_ADMIN_URL", "http://idnest-hydra:4445"],
      ["KRATOS_ADMIN_URL", "http://idnest-kratos:4434"],
      ["KRATOS_PUBLIC_URL", kratos],
      ["KRATOS_INTERNAL_URL", "http://idnest-kratos:4433"],
      ["HYDRA_URLS_SELF_ISSUER", `${hydra}/`],
      ["AUTH_RETURN_TO_ALLOWED_ORIGINS", admin],
      ["ADMIN_CORS_ALLOWED_ORIGINS", admin],
      ["AUTHZ_DATABASE_URL", values.AUTHZ_DATABASE_URL],
      ["CONSENT_GATE_MODE", values.CONSENT_GATE_MODE],
      ["CONSENT_ACTION_SECRET", values.CONSENT_ACTION_SECRET],
      ["AUTH_BRANDING_MODE", values.AUTH_BRANDING_MODE],
      ["AUTH_STRICT_UNMAPPED_CLIENTS", values.AUTH_STRICT_UNMAPPED_CLIENTS],
      ["AUTH_TRANSACTION_TTL_SECONDS", values.AUTH_TRANSACTION_TTL_SECONDS],
      ["AUTH_TRANSACTION_SECRET", values.AUTH_TRANSACTION_SECRET],
      ["AUTH_AUDIT_HASH_SECRET", values.AUTH_AUDIT_HASH_SECRET],
      ["DELEGATION_TOKEN_ISSUER", `${auth}/delegation`],
      ["DELEGATION_BROKER_AUDIENCE", values.DELEGATION_BROKER_AUDIENCE],
      ["DELEGATION_GRANT_TTL_SECONDS", values.DELEGATION_GRANT_TTL_SECONDS],
      ["DELEGATION_SIGNING_KEY_ID", values.DELEGATION_SIGNING_KEY_ID],
      ["DELEGATION_SIGNING_PRIVATE_KEY_B64", values.DELEGATION_SIGNING_PRIVATE_KEY_B64],
      ["AUTH_ASSET_ALLOWED_ORIGINS", values.AUTH_ASSET_ALLOWED_ORIGINS],
      ["AUTH_BASE_URL", auth],
      ["ADMIN_PUBLIC_ORIGIN", admin],
      ["ADMIN_BOOTSTRAP_EMAILS", values.ADMIN_BOOTSTRAP_EMAILS],
    ]),
    "admin-app.env": lines([
      ["HYDRA_ADMIN_URL", "http://idnest-hydra:4445"],
      ["KRATOS_ADMIN_URL", "http://idnest-kratos:4434"],
      ["KRATOS_PUBLIC_URL", kratos],
      ["KRATOS_INTERNAL_URL", "http://idnest-kratos:4433"],
      ["ADMIN_CORS_ALLOWED_ORIGINS", admin],
      ["ADMIN_CSRF_SECRET", values.ADMIN_CSRF_SECRET],
      ["AUTHZ_DATABASE_URL", values.AUTHZ_DATABASE_URL],
      ["AUTH_ASSET_ALLOWED_ORIGINS", values.AUTH_ASSET_ALLOWED_ORIGINS],
      ["ADMIN_PUBLIC_ORIGIN", admin],
      ["ADMIN_BOOTSTRAP_EMAILS", values.ADMIN_BOOTSTRAP_EMAILS],
      ["ADMIN_OIDC_CLIENT_SECRET", values.ADMIN_OIDC_CLIENT_SECRET],
      ["ADMIN_OIDC_AUTHORITY", `${hydra}/`],
      ["ADMIN_OIDC_TOKEN_URL", "http://idnest-hydra:4444/oauth2/token"],
      ["ADMIN_OIDC_REDIRECT_URIS", `${admin}/api/admin/auth/callback`],
      ["ADMIN_AUTH_POST_LOGOUT_REDIRECT_URIS", `${admin}/auth/logout`],
      ["ADMIN_FRONTEND_API_BASE_URL", "/api"],
      ["ADMIN_FRONTEND_AUTH_LOGOUT_URL", `${auth}/logout`],
    ]),
  };

  mkdirSync(outputDirectory, { recursive: true, mode: 0o700 });
  chmodSync(outputDirectory, 0o700);
  for (const [name, content] of Object.entries(files)) {
    atomicWrite(resolve(outputDirectory, name), content);
  }
  process.stdout.write(`Rendered validated ${environment} configuration to ${outputDirectory}\n`);
}

function usage() {
  process.stderr.write(
    "Usage:\n" +
      "  environment.mjs create development|production ENV_FILE\n" +
      "  environment.mjs validate development|production ENV_FILE\n" +
      "  environment.mjs render development|production ENV_FILE OUTPUT_DIRECTORY\n",
  );
  process.exit(2);
}

const [command, environmentValue, ...args] = process.argv.slice(2);
if (!command || !environmentValue) usage();
const environment = requireEnvironment(environmentValue);

switch (command) {
  case "create": {
    if (args.length !== 1) usage();
    create(environment, resolve(args[0]));
    break;
  }
  case "validate": {
    if (args.length !== 1) usage();
    validateSource(environment, parseEnv(resolve(args[0])));
    process.stdout.write(`Validated ${environment} source environment.\n`);
    break;
  }
  case "render": {
    if (args.length !== 2) usage();
    render(environment, parseEnv(resolve(args[0])), resolve(args[1]));
    break;
  }
  default:
    usage();
}
