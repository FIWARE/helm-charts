# Implementation Plan: The TMForum Helm-Chart should allow the configuration of either Postgres or NGSI-LD as storage backend

## Overview
tmforum-api 3.x (chart appVersion 3.1.0) stores its entities in exactly one backend, the Micronaut
environment `postgresql`, `orion-ld` or `scorpio`. Today `charts/tm-forum-api` can only reach that
through the raw `defaultConfig.environments` list. This plan adds a typed `storageBackend` selector
and a `postgresql` connection block, wired into both workload templates through shared helpers. It
also adds render tests and docs, and bumps the chart to 0.21.0.

### Decisions (fixed for all steps)
1. **No default backend.** `storageBackend` defaults to `""`. When it is unset, nothing new is
   rendered, so the default render and every existing values file render byte-identically to
   `main` (repo rule). The README and CHANGELOG tell 3.x users that they must set it.
2. **No PostgreSQL subchart.** The chart connects to an external database. The password, and
   optionally the user, comes from an existing Secret via `secretKeyRef`. It is never a plain value.
3. **`defaultConfig.environments` stays** (ticket 218, already released). `storageBackend` is the
   preferred path. Rendering fails if `environments` names a *different* backend than
   `storageBackend`. Naming the same one is deduplicated.
4. **Gating only on `storageBackend`.** With `postgresql` selected, the chart does not render the
   NGSI-LD env vars (`MICRONAUT_HTTP_SERVICES_READ_TIMEOUT`, `MICRONAUT_HTTP_SERVICES_NGSI_PATH`,
   `MICRONAUT_HTTP_SERVICES_NGSI_URL`) or the `health.broker` block (`MICRONAUT_HTTP_SERVICES_NGSIHEALTH_*`,
   `ENDPOINTS_HEALTH_BROKER_*`). The legacy `environments: [postgresql]` path is not inspected
   and keeps rendering exactly as in 0.20.1.
5. **Per-API override.** `apis[].storageBackend` replaces the default. `apis[].postgresql` is
   *merged* over `defaultConfig.postgresql`, so that, for example, only `database` can differ per API.
   The all-in-one Deployment uses `defaultConfig` only.
6. **`MICRONAUT_ENVIRONMENTS` order:** `<cache>,<storageBackend>,<environments...>`, then `uniq`.
   The value stays unquoted, as it is today.

## Steps

### Step 1: Values and storage helpers
Add the values keys and the helpers. Do not wire them into templates yet, so the render does not
change.

- `charts/tm-forum-api/values.yaml`, in `defaultConfig` next to `environments`, with helm-docs
  `# --` one-liners in the file's style:
  ```yaml
  # -- storage backend of tmforum-api 3.x: `postgresql`, `orion-ld` or `scorpio`. Unset renders nothing (app default is `postgresql`) ...
  storageBackend: ""
  ## PostgreSQL connection, used only with storageBackend `postgresql`. Unset keys keep the app default.
  postgresql:
    host:            # POSTGRES_HOST
    port:            # POSTGRES_PORT
    database:        # POSTGRES_DB
    user:            # POSTGRES_USER
    existingSecret: ""   # Secret holding the password (and optionally the user)
    passwordKey: password  # key in existingSecret -> POSTGRES_PASSWORD
    userKey: ""          # if set, POSTGRES_USER comes from existingSecret instead of `user`; requires existingSecret
    pool:
      initialSize:               # POSTGRES_POOL_INITIAL_SIZE
      maxSize:                   # POSTGRES_POOL_MAX_SIZE
      maxAcquireTime:            # POSTGRES_POOL_MAX_ACQUIRE_TIME (ISO-8601, e.g. PT10S)
      maxCreateConnectionTime:   # POSTGRES_POOL_MAX_CREATE_CONNECTION_TIME (ISO-8601)
    statementTimeout:            # POSTGRES_STATEMENT_TIMEOUT (milliseconds)
  ```
  Write the comments as helm-docs `# --` lines, not the trailing comments above. Update the
  `environments` comment to point at `storageBackend` as the preferred way to name a backend.
  Update the `ngsiLd` and `health.broker` comments to say that they are ignored with `postgresql`.
- `charts/tm-forum-api/templates/_helpers.tpl`. Append these helpers, each with a 1-3 line
  `{{/* */}}` comment like `tmforum.accessPolicy.env`. Each takes
  `dict "root" $ "api" <api entry or (dict)>`.
  - `tmforum.storage.backend`: returns `api.storageBackend`, falling back to
    `root.Values.defaultConfig.storageBackend`, or `""`. It `fail`s on a value outside
    `postgresql|orion-ld|scorpio`. It also `fail`s when it is non-empty and
    `defaultConfig.environments` contains a different backend name. The message names both values.
    Keep the allowed list in one place (a `list` literal in the helper), not repeated.
  - `tmforum.micronautEnvironments`: returns
    `concat (list <cache>) (compact (list <backend>)) (environments | default list) | uniq | join ","`.
    `<cache>` is `redis` if `root.Values.redis.enabled`, else `in-memory`. With no backend set,
    the output equals today's inline expression.
  - `tmforum.postgresql.env`: renders nothing unless the backend is `postgresql`. It merges
    `api.postgresql` over `defaultConfig.postgresql` with
    `merge (deepCopy (.api.postgresql | default dict)) (deepCopy (.root.Values.defaultConfig.postgresql | default dict))`.
    The `| default dict` is required: `deepCopy` of a missing key (always the case for the
    all-in-one `(dict)`, and for any `apis[]` entry without its own block) fails at render time.
    It then renders one `- name/value` (quoted) entry per set key. Use the same `dict` path→env-name +
    definedness-gate pattern as `tmforum.accessPolicy.env` (and factor the nested-path lookup out
    if that avoids a copy). `POSTGRES_PASSWORD` is rendered only when `existingSecret` is set,
    as `valueFrom.secretKeyRef {name: existingSecret, key: passwordKey}`. `POSTGRES_USER` comes
    from the Secret when `userKey` is set, otherwise from `user` if that is set. It `fail`s when
    `userKey` is set but `existingSecret` is empty, because that would render a `secretKeyRef`
    with an empty name, which the API server rejects. Never render the same env name twice.
- Acceptance: `helm lint charts/tm-forum-api` passes. `helm template` output is byte-identical to
  `main` for the default values and for `--set allInOne.enabled=true` / `--set redis.enabled=true`,
  because the helpers are not called yet.

### Step 2: Wire the storage backend into both workload templates
Use the Step 1 helpers in `charts/tm-forum-api/templates/deployment.yaml` (per API, pass
`"api" .`) and in `templates/deploy-all-in-one.yaml` (pass `"api" (dict)`).

- Resolve `$backend` once per Deployment through `tmforum.storage.backend`. This also runs the
  validation.
- Replace the four inline `MICRONAUT_ENVIRONMENTS` values (redis and in-memory branch in each
  file) with `include "tmforum.micronautEnvironments"`. Keep the cache env vars as they are.
- Wrap the NGSI-LD env block and the `health.broker` block in `{{- if ne $backend "postgresql" }}`.
- Insert the PostgreSQL env through the same empty-safe pattern as access policy:
  `{{- with include "tmforum.postgresql.env" … }}{{- . | nindent 12 }}{{- end }}`. Place it
  before `additionalEnvVars`, so user extras still come last.
- Acceptance, checked with `helm template` and recorded in the PR description:
  - Default values, `allInOne.enabled=true` and `redis.enabled=true` each render byte-identically
    to `main`. Diff against a `git worktree` of `main` after `helm dependency build`.
  - `storageBackend=scorpio` gives `MICRONAUT_ENVIRONMENTS: in-memory,scorpio`, and the NGSI env is
    still present.
  - `storageBackend=postgresql` with host and `existingSecret` set gives `in-memory,postgresql` and
    the `POSTGRES_*` entries with `secretKeyRef`. No `MICRONAUT_HTTP_SERVICES_NGSI*` or
    `ENDPOINTS_HEALTH_BROKER_*` appears, even with `health.broker.enabled=true`.
  - Per-API: one entry of `apis[]` with `storageBackend: orion-ld` while the default is
    `postgresql`, and one entry overriding only `postgresql.database`.
  - `allInOne.enabled=true` + `storageBackend=postgresql`, and an `apis[]` entry without its own
    `postgresql` block, both render (no `deepCopy` of nil).
  - `storageBackend=postgresql` + `environments=[scorpio]`, `storageBackend=foo`, and
    `postgresql.userKey` set without `postgresql.existingSecret` fail with clear messages.
  - `helm lint` and `helm template … | kubeconform -strict -ignore-missing-schemas` pass.

### Step 3: Render tests for the storage backends
Turn the Step 2 checks into a repeatable script, following the `scripts/test-common.sh` style.

- `charts/tm-forum-api/ci/`: valid values fixtures only, `storage-postgresql-values.yaml`,
  `storage-orion-ld-values.yaml`, `storage-scorpio-values.yaml`,
  `storage-per-api-override-values.yaml` and `storage-all-in-one-postgresql-values.yaml`. The
  per-API fixture keeps at least one `apis[]` entry with no `postgresql` key while the backend is
  `postgresql`; together with the all-in-one fixture this covers the nil-merge path. `ci/`
  follows the chart-testing convention (as `charts/dsc-consent-manager/ci/` does), under which
  every `ci/*-values.yaml` must lint and render cleanly, so no deliberately failing fixture goes
  there.
- `charts/tm-forum-api/.helmignore` (new): the standard `helm create` patterns plus `ci/`, so the
  fixtures stay out of the chart tarball published to GitHub Pages and quay.io.
- `scripts/test-tm-forum-api.sh`: run `helm dependency update` (`Chart.lock` is gitignored, so `build` cannot resolve the HTTP repo), then render each valid fixture
  and assert with `grep` (no extra tools) that the expected env names/values are present and the
  NGSI/broker-health ones are absent on postgres. Run each valid render through kubeconform if it
  is on `PATH`. Drive the three failure cases from the script with `--set`
  (`defaultConfig.storageBackend=postgresql` + `defaultConfig.environments={scorpio}`,
  `defaultConfig.storageBackend=foo`, and `defaultConfig.storageBackend=postgresql` +
  `defaultConfig.postgresql.userKey=username` with no `existingSecret`) and assert that `helm template` exits non-zero with the
  expected message. Drive it from a table of case → expectations, not copy-pasted blocks.
  Use named variables for the release name and namespace. Exit with the number of failures,
  printing PASS/FAIL like `test-common.sh`.
- `.github/workflows/check.yml`: add a `tm-forum-api-tests` job (needs `lint`) that mirrors
  `common-tests` and runs the script. Add it to `chart-version.needs`.
- Acceptance: the script passes locally, and it fails when a gate from Step 2 is reverted (check
  this once by hand). `helm template charts/tm-forum-api -f <fixture>` succeeds for every file in
  `ci/`, and `helm package charts/tm-forum-api` produces a tarball without `ci/`.
  `./lint.sh` and `./eval.sh` stay green.

### Step 4: Documentation, CHANGELOG, version bump
- `charts/tm-forum-api/README.md.gotmpl`: new `## Storage backend` section before
  `## Access policy`. It explains the three backends and that 3.x requires `storageBackend`
  (with the shipped `ngsiLd.url` and no backend, the app aborts at startup). It gives a
  PostgreSQL example (host, database, `existingSecret`) and a Scorpio example, and notes that
  `ngsiLd`/`health.broker` are ignored on postgres and that `environments` must not name a second
  backend. Change the Access-policy example from `environments: [scorpio]` to
  `storageBackend: scorpio`.
- Regenerate `charts/tm-forum-api/README.md` with helm-docs (`helm-docs --chart-search-root charts/tm-forum-api`;
  install with `go install github.com/norwoodj/helm-docs/cmd/helm-docs@latest` if missing).
- `charts/tm-forum-api/Chart.yaml`: `version: 0.21.0`. The PR needs the label `minor`.
- `charts/tm-forum-api/CHANGELOG.md`: rename the existing `## 0.21.0` heading to `## 0.20.1`
  (ticket 218 was released as 0.20.1). Add a new `## 0.21.0` section covering `storageBackend`,
  the `postgresql` block, the per-API override, the fail cases, and the postgres gating of the
  NGSI/broker-health env. Add a migration note: replace `environments: [<backend>]` with
  `storageBackend: <backend>`, and move any `POSTGRES_*` in `additionalEnvVars` to the new block.
- `AGENTS.md`: delete the "In-flight: TMForum storage backend (ticket 220)" section. Add a couple
  of durable bullets to "tm-forum-api specifics": the `storageBackend`/`postgresql` keys, the
  helpers and `scripts/test-tm-forum-api.sh`.
  _Deferred:_ step agents must not edit `AGENTS.md` (it is the cached system-prompt prefix). The step-4
  PR leaves it untouched; a plan-mode agent applies this edit on the plan branch.
- Acceptance: `./lint.sh`, `./eval.sh` and `scripts/test-tm-forum-api.sh` pass. The README values
  table lists the new keys.
