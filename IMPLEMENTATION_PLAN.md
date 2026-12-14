# Implementation Plan: Helm-Chart for schema-registry

## Overview
Add a new application chart `charts/schema-registry` for
[wistefan/schema-registry](https://github.com/wistefan/schema-registry). It is modelled on
`charts/trusted-issuers-list` (TIL) and on the `common`-library conventions in `AGENTS.md`.
The chart deploys the Micronaut native image `quay.io/seamware/schema-registry:0.0.1`
against an external PostgreSQL. The read-only TSR API (port 8080) is exposed through
ingress/route. The unauthenticated management API (port 8081) stays cluster-internal by
default.

## Design decisions (apply to every step)
- **Location / naming:** `charts/schema-registry/`, chart name `schema-registry`, helper
  prefix `schemaRegistry.*` (camelCase, as in `consentManager.*`).
- **Dependency:** `common` `version: "0.1.2"`, `repository: "https://fiware.github.io/helm-charts"`,
  exactly as in `charts/trusted-issuers-list/Chart.yaml`. Add a chart-local `.gitignore`
  (`Chart.lock`, `charts/`) copied from TIL. Run `helm dependency update charts/schema-registry`
  before linting.
- **Chart.yaml:** `apiVersion: v2`, `version: 0.0.1`, `appVersion: 0.0.1`, `description`, FIWARE
  `icon`, `keywords` (FIWARE, schema-registry, trusted-schemas-registry, DSBA,
  VerifiableCredentials), `sources: [https://github.com/wistefan/schema-registry]`,
  `maintainers: [{name: wistefan, email: stefan.wiedemann@seamware.com}]`. No CHANGELOG is
  needed for an initial chart.
- **No bundled PostgreSQL.** There is no in-memory fallback (unlike TIL's H2), so the chart
  always renders `DATASOURCES_DEFAULT_*`. Defaults are placeholders, as in TIL
  (`host: postgresql`, `port: 5432`, `name: schema_registry`, `username: schema_registry`,
  `password: password`), so that `helm template` with default values still works for
  `./eval.sh`. Do **not** use `required` on DB values.
- **Two Services, not one multi-port Service.**
  - `fiwareCommon.route.tpl` emits no `spec.port`, so a two-port Service would make the
    Route's target port ambiguous. Keeping 8081 off the main Service also matches the
    upstream advice not to expose management.
  - Main Service: `fiwareCommon.service.tpl` with one port, `name: http`, `service.port` →
    `.Values.port` (8080).
  - Management Service: **hand-rolled**, in the style of
    `charts/trusted-issuers-list/templates/service.yaml`. `fiwareCommon.service.tpl` in
    `common` 0.1.2 declares `nameOverride` but never applies it: `metadata.name` is always
    `fiwareCommon.names.fullname`, so a second include would duplicate the main Service's
    name. Body:
    - `metadata.name`: `schemaRegistry.managementServiceName` (`<fullname>-management`);
      `namespace: {{ $.Release.Namespace | quote }}`;
      `labels`: `schemaRegistry.labels`; `annotations` from `service.annotations`.
    - `spec.type`: `.Values.service.type`; one port, `name: http-management`,
      `port: .Values.service.managementPort`, `targetPort: .Values.managementPort` (8081).
    - `spec.selector`: `fiwareCommon.labels.matchLabels`, the same selector the main Service
      and the Deployment use, so the pods match.
  - Do **not** call `fiwareCommon.service.tpl` with `component` for the management Service:
    it changes the selector labels and the pods would no longer match. `component` is safe
    on the management Ingress and Route (Step 2): they have no selector, so it only renames
    them to `<fullname>-management` and adds an `app.kubernetes.io/component` label.
  - Fixing `nameOverride` in `common` needs a new `common` release plus a dependency bump.
    Out of scope for this ticket (it likely affects the scorpio-broker NodePort Services
    too); report it to the maintainer separately.
- **Scheduling fields:** canonical `{{- with .Values.deployment.X }}` blocks for
  `priorityClassName`, `topologySpreadConstraints`, `nodeSelector`, `affinity`, `tolerations`,
  ordered as in `charts/trusted-issuers-list/templates/deployment.yaml`. Use the helm-docs
  values snippet from AGENTS.md.
- **Docs density:** helm-docs `# --` one-liner per key in `values.yaml` (with `# ref:` where
  TIL has one). One `{{/* */}}` block of 1-3 lines above each `define`. Templates mostly
  uncommented.
- **Do not** write `README.md` by hand and do not run helm-docs: the `chart-version` job in
  `check.yml` generates it.

## Steps

### Step 1: Chart skeleton — Chart.yaml, values, helpers, Deployment, Services, Secret, ServiceAccount
Create the minimal installable chart.

Files:
- `charts/schema-registry/Chart.yaml`, `charts/schema-registry/.gitignore` (see design
  decisions).
- `charts/schema-registry/values.yaml`. Use TIL's `values.yaml` as the template for layout
  and comment style, minus TIL-specific keys (`prometheus`, `config`, `dialect`,
  `persistence`, `tir` ingress/route):
  - `nameOverride`, `fullnameOverride`
  - `service`: `type: ClusterIP`, `port: 8080`, `managementPort: 8081`, `annotations: {}`
  - `serviceAccount.create: false`
  - `deployment`:
    - `replicaCount`, `revisionHistoryLimit`, `updateStrategy` (RollingUpdate)
    - `additionalLabels`, `additionalAnnotations`
    - `image`: `repository: quay.io/seamware/schema-registry`, `tag: ""` → falls back to
      `.Chart.AppVersion`, `pullPolicy: IfNotPresent`
    - `resources: {}`, `args: []` (e.g. `-Xmx256m`)
    - the five scheduling keys
    - `livenessProbe` / `readinessProbe` / `startupProbe` blocks, values copied from TIL
  - `port: 8080`, `managementPort: 8081`
  - `registry.baseUrl: ""` (rendered as `REGISTRY_BASE_URL` only when set; recommended in
    production)
  - `maxRequestSize: ""` (rendered as `MICRONAUT_SERVER_MAX_REQUEST_SIZE` only when set)
  - `database`: `host`, `port`, `name`, `username`, `password`,
    `existingSecret: {enabled: false, name: the-secret, key: password}` (TIL shape)
  - `additionalEnvVars: []` (list of EnvVar). TIL declares this key twice, `{}` and `[]`.
    Do not copy that bug.
  - `autoscaling: {enabled: false, ...}`. Copy TIL's block so `deployment.yaml` can gate
    `replicas` on it now. Step 2 adds the HPA template.
- `charts/schema-registry/templates/_helpers.tpl` — thin wrappers mirroring
  `charts/trusted-issuers-list/templates/_helpers.tpl`:
  - `schemaRegistry.name` / `.fullname` / `.chart` / `.labels` / `.serviceAccountName` →
    `fiwareCommon.*`
  - `schemaRegistry.secretName` / `.passwordKey`, with TIL's `existingSecret.enabled` gate,
    via `fiwareCommon.secrets.name` / `.key`, `defaultKey: "password"`
  - `schemaRegistry.managementServiceName` → `fiwareCommon.names.fullname
    (dict "context" . "component" "management")`, so the hand-rolled Service and the
    `component`-based management Ingress/Route (Step 2) share one name computation
  - `schemaRegistry.jdbcUrl` → `jdbc:postgresql://<host>:<port>/<name>`
- `templates/deployment.yaml`:
  - Deployment in TIL style: `namespace: {{ $.Release.Namespace | quote }}`;
    `replicas` only when `autoscaling.enabled` is false.
  - Container ports `http` (`.Values.port`) and `http-management` (`.Values.managementPort`).
  - Startup/liveness/readiness probes on `/health`, port `http`.
  - Env:
    - `MICRONAUT_SERVER_PORT`, `REGISTRY_MANAGEMENT_PORT`
    - `DATASOURCES_DEFAULT_URL` (from `schemaRegistry.jdbcUrl`),
      `DATASOURCES_DEFAULT_USERNAME`
    - `DATASOURCES_DEFAULT_PASSWORD` from `secretKeyRef`
      (`schemaRegistry.secretName` / `.passwordKey`)
    - optional `REGISTRY_BASE_URL`, `MICRONAUT_SERVER_MAX_REQUEST_SIZE`
    - then `additionalEnvVars`
  - `args` rendered via `{{- with .Values.deployment.args }}`.
  - The scheduling block.
- `templates/service.yaml`: the main Service as a single `fiwareCommon.service.tpl`
  include, then `---`, then the hand-rolled management Service (see design decisions).
- `templates/secret.yaml`: single `fiwareCommon.secret.tpl` include with TIL's `ternary`
  `existingSecret` handling and `data: {password: .Values.database.password}`.
- `templates/serviceaccount.yaml`: single `fiwareCommon.serviceAccount.tpl` include.

Acceptance:
- `helm dependency update charts/schema-registry && helm lint charts/schema-registry`
  passes.
- `helm template charts/schema-registry | kubeconform -strict -ignore-missing-schemas`
  passes.
- `helm template ... --set database.existingSecret.enabled=true` renders no Secret, and
  the Deployment references `the-secret`/`password`.
- `--set deployment.priorityClassName=x` renders `priorityClassName: x`.
- Both Services select the pod labels.
- The two Services have distinct `metadata.name`s (`<fullname>` and
  `<fullname>-management`). Lint and kubeconform do not catch duplicates, so check the
  render for repeated kind/name pairs, e.g.
  `helm template rel charts/schema-registry | grep -A2 '^kind:' | grep -E '^kind:|^  name:' | paste - - | sort | uniq -d`
  must print nothing.

### Step 2: Exposure and operations — Ingress, Route, HPA, NOTES.txt
Files:
- `values.yaml`: add
  - `ingress` (`enabled: false`, `className`, `annotations`, `hosts`, `tls`) and `route`
    (`enabled: false`, `host`, `annotations`, `tls`), in the shapes `fiwareCommon.ingress.tpl`
    / `fiwareCommon.route.tpl` expect. Example host paths: `/trusted-schemas-registry` and
    `/health`.
  - `ingress.management` / `route.management` sub-blocks, same shape, `enabled: false`. The
    comment must warn that the management API has no authentication.
  - Complete the `autoscaling` comments if needed (`apiVersion`, `minReplicas`,
    `maxReplicas`, `metrics`).
- `templates/ingress.yaml`: `fiwareCommon.ingress.tpl` include for the TSR port
  (`servicePort: .Values.service.port`).
- `templates/ingress-management.yaml`: single `fiwareCommon.ingress.tpl` include with
  `ingress: .Values.ingress.management`, `component: "management"`,
  `serviceName: (include "schemaRegistry.managementServiceName" .)` and
  `servicePort: .Values.service.managementPort`. `component` makes the Ingress name
  `<fullname>-management`, so it does not collide with the main Ingress.
- `templates/route.yaml`: `fiwareCommon.route.tpl` include. It targets the single-port main
  Service.
- `templates/route-management.yaml`: single `fiwareCommon.route.tpl` include with
  `route: .Values.route.management` and `component: "management"`. The helper uses the
  component-suffixed fullname for both `metadata.name` and `spec.to.name`, so the Route is
  named `<fullname>-management` and targets the management Service.
- `templates/deployment-hpa.yaml`: single `fiwareCommon.hpa.tpl` include, as in TIL.
- `templates/NOTES.txt`: short notes covering
  - how to reach the TSR API (ingress/route host or `kubectl port-forward` to the main
    Service)
  - a reminder that management sits on `<fullname>-management:8081` and is
    unauthenticated
  - a warning when `registry.baseUrl` is empty
- `Chart.yaml`: add annotation `charts.openshift.io/name: schema-registry`. AGENTS.md
  convention for charts shipping a Route.

Acceptance:
- Lint and kubeconform pass with defaults.
- They also pass with `--set ingress.enabled=true --set route.enabled=true
  --set ingress.management.enabled=true --set route.management.enabled=true
  --set autoscaling.enabled=true`.
- In that render, all four exposure objects have distinct names, the management
  Ingress/Route point at `<fullname>-management`, and the Deployment has no `replicas`.

### Step 3: initData post-install hook — seed schemas through the management API
Mirror TIL's `initdata-cm.yaml` and `post-hook-initdata.yaml`.

Files:
- `values.yaml`: add an `initData` block:
  - `initEnabled: false`, `hook: post-install`, `backoffLimit: 1`. Not
    `post-install,post-upgrade` as in TIL: upstream `POST /schema` returns `201` with a new
    `schemaId` each call, so re-running on upgrade would register duplicates. The `hook`
    comment must say so.
  - `image` for the curl job (`alpine/curl`, as TIL's hook Job)
  - `schemas: []`, each entry `{name, schema}`. Add a commented example whose payload matches
    the upstream `POST /schema` request body: check the upstream README / OpenAPI in
    wistefan/schema-registry before writing it.
- `templates/initdata-cm.yaml`: ConfigMap `<fullname>-init-data-cm` with one `<name>.json`
  per schema and an `entrypoint.sh` that fails loudly instead of TIL's bare `curl` lines:
  - starts with `set -eu`;
  - waits for readiness (Flyway may still be migrating when a post-install hook fires):
    `curl --fail --silent --retry <N> --retry-delay <s> --retry-connrefused
    ${REGISTRY_HEALTH_URL}`, with the retry count and delay as named values
    (`initData.retries`, `initData.retryDelaySeconds`);
  - then per entry `curl --fail --retry <N> --retry-connrefused -X POST
    ${REGISTRY_HOST}:${REGISTRY_PORT}/schema --header "Content-Type: application/json"
    -d @/data/<name>.json`.
  A failed POST then exits non-zero, so `backoffLimit` takes effect.
- `templates/post-hook-initdata.yaml`: Job with `helm.sh/hook: {{ .Values.initData.hook }}`,
  `helm.sh/hook-delete-policy`, and the TIL `backoffLimit`.
  - `REGISTRY_HOST` = `schemaRegistry.managementServiceName`,
    `REGISTRY_PORT` = `.Values.service.managementPort`,
    `REGISTRY_HEALTH_URL` = `<fullname>:<service.port>/health` (main Service).
  - Mount the ConfigMap at `/data`.
  - Copy the rest of the Job body from
    `charts/trusted-issuers-list/templates/post-hook-initdata.yaml`, swapping helper names.

Acceptance:
- Lint and kubeconform pass with defaults: no Job/ConfigMap rendered.
- They also pass with `--set initData.initEnabled=true` plus one example schema
  (`-f` a small values file under `/tmp`, not committed).
- The rendered script POSTs to the management Service and port, starts with `set -eu`,
  and every `curl` carries `--fail`.
- The rendered Job's `helm.sh/hook` is `post-install` by default.

### Step 4: CI registration, AGENTS.md update and full-repo verification
Files:
- `.github/workflows/check-chart-updates.yml`: add `schema-registry` to the matrix,
  alphabetically. The job warns and skips when upstream has no GitHub release yet, so
  adding it is safe.
- `AGENTS.md`:
  - Add `schema-registry` to the chart list (count 32 total: 31 application + 1 library).
  - Note it in the Pod Scheduling coverage numbers (`deployment.*` prefix).
  - In Key Conventions, change `service.tpl` (multi-port, `nameOverride`) to say that
    `nameOverride` is accepted but ignored in `common` 0.1.2, so a second Service needing
    its own name must be hand-rolled (as `schema-registry`'s management Service is).
  - Delete the "In-flight: schema-registry chart" section.
- Run `./build.sh`, `./lint.sh` and `./eval.sh` from the repo root. All must pass,
  `schema-registry` included.

Acceptance:
- All three scripts pass.
- `git status` shows no `Chart.lock` or `charts/schema-registry/charts/` tracked.
- The PR description tells the maintainer to apply a semver label (`minor` suggested). For
  a chart new on `main`, the `chart-version` job may bump `0.0.1`: say so in the PR so the
  maintainer can check the resulting version.
