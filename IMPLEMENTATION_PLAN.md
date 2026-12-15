# Implementation Plan: Helm-Chart for schema-registry

## Overview
Add a new application chart `charts/schema-registry` for
[wistefan/schema-registry](https://github.com/wistefan/schema-registry). It is modelled on
`charts/trusted-issuers-list` (TIL) and on the `common`-library conventions in `AGENTS.md`.
The chart deploys the Micronaut native image `quay.io/seamware/schema-registry:0.0.1`
against an external PostgreSQL. Each API gets its own Ingress, enabled independently:
`ingress.tsr` for the read-only TSR API (port 8080) and `ingress.management` for the
unauthenticated management API (port 8081). Both are off by default. The management Service
is `ClusterIP` by default, whatever the TSR Service's type. The OpenShift Route covers the
TSR API only.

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
    Route's target port ambiguous. Keeping 8081 off the main Service also lets the management
    Service keep its own type and annotations.
  - Main Service: `fiwareCommon.service.tpl` with one port, `name: http`, `service.port` →
    `.Values.port` (8080).
  - Management Service: **hand-rolled**, in the style of
    `charts/trusted-issuers-list/templates/service.yaml`. `fiwareCommon.service.tpl` in
    `common` 0.1.2 declares `nameOverride` but never applies it: `metadata.name` is always
    `fiwareCommon.names.fullname`, so a second include would duplicate the main Service's
    name. Body:
    - `metadata.name`: `schemaRegistry.managementServiceName` (`<fullname>-management`);
      `namespace: {{ $.Release.Namespace | quote }}`;
      `labels`: `schemaRegistry.labels`; `annotations` from `service.management.annotations`.
    - `spec.type`: `.Values.service.management.type` (default `ClusterIP`); one port,
      `name: http-management`, `port: .Values.service.management.port`,
      `targetPort: .Values.managementPort` (8081).
    - `spec.selector`: `fiwareCommon.labels.matchLabels`, the same selector the main Service
      and the Deployment use, so the pods match.
  - The management Service has its own `service.management.{type,port,annotations}` and
    never reads `service.type` / `service.annotations`. Switching the TSR Service to
    `NodePort`/`LoadBalancer` (or adding cloud LB annotations) must not expose the
    unauthenticated management port. Upstream: "Do not expose the management port to
    untrusted networks".
  - Do **not** call `fiwareCommon.service.tpl` with `component` for the management Service:
    it changes the selector labels and the pods would no longer match.
  - Fixing `nameOverride` in `common` needs a new `common` release plus a dependency bump.
    Out of scope for this ticket (it likely affects the scorpio-broker NodePort Services
    too); report it to the maintainer separately.
- **Two Ingresses, individually enabled** (maintainer decision on PR #26), in the
  `ingress.<name>.{enabled,className,annotations,hosts,tls}` shape of TIL's
  `ingress.til` / `ingress.tir`:
  - `ingress.tsr` → `templates/ingress.yaml`: `fiwareCommon.ingress.tpl` with
    `servicePort: .Values.service.port`. Name and backend: `<fullname>`.
  - `ingress.management` → `templates/ingress-management.yaml`: `fiwareCommon.ingress.tpl`
    with `component: "management"`, `serviceName: schemaRegistry.managementServiceName`,
    `servicePort: .Values.service.management.port`. Name and backend:
    `<fullname>-management`. The helper has no selector, so `component` only renames the
    object and adds a label.
  - Both default to `enabled: false`. Upstream warns: "Anyone who can reach the management
    port can add revisions to any schema (which changes what `GET /schemas/{schemaId}`
    returns) or delete a schema with its whole history." Every warning text the chart ships
    (`service.management` and `ingress.management` values comments, NOTES) names both
    risks, writes **and** deletion with data loss, and says to protect it (auth or
    IP-allowlist annotations of the ingress controller, TLS).
  - The Route stays TSR-only (`route`, targeting `<fullname>`); no management Route was
    requested.
- **No schema seeding** (maintainer decision on PR #26): no `initData` hook, ConfigMap or
  Job. Schemas are added through the management API after install.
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
  `persistence`, `initData`, `tir` ingress/route):
  - `nameOverride`, `fullnameOverride`
  - `service`: `type: ClusterIP`, `port: 8080`, `annotations: {}`, and
    `management: {type: ClusterIP, port: 8081, annotations: {}}`. The `management` comment
    says the API is unauthenticated (anyone reaching it can rewrite or delete any schema
    with its whole history) and the type should stay `ClusterIP`.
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
  - `additionalEnvVars: []` (list of EnvVar). Declare it once, spelled correctly. TIL has a
    misspelled, unused `additonalEnvVars: []` and defaults the real key to `{}`; copy neither.
  - `autoscaling: {enabled: false, ...}`. Copy TIL's block so `deployment.yaml` can gate
    `replicas` on it now. Step 2 adds the HPA template.
- `charts/schema-registry/templates/_helpers.tpl` — thin wrappers mirroring
  `charts/trusted-issuers-list/templates/_helpers.tpl`:
  - `schemaRegistry.name` / `.fullname` / `.chart` / `.labels` / `.serviceAccountName` →
    `fiwareCommon.*`
  - `schemaRegistry.secretName` / `.passwordKey`, with TIL's `existingSecret.enabled` gate,
    via `fiwareCommon.secrets.name` / `.key`, `defaultKey: "password"`
  - `schemaRegistry.managementServiceName` → `fiwareCommon.names.fullname
    (dict "context" . "component" "management")` (`<fullname>-management`), used by the
    hand-rolled Service and the management Ingress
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
- `--set service.type=LoadBalancer` leaves the management Service `ClusterIP`, and
  `service.annotations` do not appear on it.
- The two Services have distinct `metadata.name`s (`<fullname>` and
  `<fullname>-management`). Lint and kubeconform do not catch duplicates, so check the
  render for repeated kind/name pairs, e.g.
  `helm template rel charts/schema-registry | grep -A2 '^kind:' | grep -E '^kind:|^  name:' | paste - - | sort | uniq -d`
  must print nothing.

### Step 2: Exposure and operations — Ingress, Route, HPA, NOTES.txt
Two individually enabled Ingresses (TSR, management); Route for TSR only (see design
decisions).

Files:
- `values.yaml`: add
  - `ingress.tsr` and `ingress.management`, each `{enabled: false, className, annotations,
    hosts, tls}` in the shape `fiwareCommon.ingress.tpl` expects. Example paths:
    `/trusted-schemas-registry` and `/health` for `tsr`, `/schema` for `management`. The
    `management` comment says the API is unauthenticated, lets anyone reaching it rewrite or
    delete any schema with its whole history, and must be protected.
  - `route` (`enabled: false`, `host`, `annotations`, `tls`) in the shape
    `fiwareCommon.route.tpl` expects.
  - Complete the `autoscaling` comments if needed (`apiVersion`, `minReplicas`,
    `maxReplicas`, `metrics`).
- `templates/ingress.yaml`: `fiwareCommon.ingress.tpl` include with `ingress:
  .Values.ingress.tsr`, `servicePort: .Values.service.port`.
- `templates/ingress-management.yaml`: `fiwareCommon.ingress.tpl` include with `ingress:
  .Values.ingress.management`, `component: "management"`, `serviceName:
  schemaRegistry.managementServiceName`, `servicePort: .Values.service.management.port`.
- `templates/route.yaml`: `fiwareCommon.route.tpl` include. It targets the single-port main
  Service.
- `templates/deployment-hpa.yaml`: single `fiwareCommon.hpa.tpl` include, as in TIL.
- `templates/NOTES.txt`: short notes covering
  - how to reach the TSR API (ingress/route host or `kubectl port-forward` to the main
    Service)
  - a reminder that management sits on `<fullname>-management:<service.management.port>`,
    is unauthenticated (writes and deletes), is reachable via `kubectl port-forward`, and
    should be restricted with a NetworkPolicy (upstream advice)
  - when `ingress.management.enabled`, a warning that the unauthenticated management API
    is now published, that anyone reaching it can rewrite or delete any schema with its
    whole history, and that it must be protected at the ingress
  - a warning when `registry.baseUrl` is empty
- `Chart.yaml`: add annotation `charts.openshift.io/name: schema-registry`. AGENTS.md
  convention for charts shipping a Route.

Acceptance:
- Lint and kubeconform pass with defaults.
- They also pass with `--set ingress.tsr.enabled=true --set ingress.management.enabled=true
  --set route.enabled=true --set autoscaling.enabled=true` (plus one host per Ingress).
- In that render:
  - Ingress `<fullname>` backs onto Service `<fullname>`, port `service.port`.
  - Ingress `<fullname>-management` backs onto Service `<fullname>-management`, port
    `service.management.port`.
  - The Route `spec.to.name` is `<fullname>`.
  - The Step 1 duplicate kind/name check prints nothing, and the Deployment has no
    `replicas`.
- Each Ingress renders alone: enabling only `ingress.tsr` renders one Ingress
  (`<fullname>`), enabling only `ingress.management` renders one Ingress
  (`<fullname>-management`).

### Step 3: CI registration, AGENTS.md update and full-repo verification
Files:
- `.github/workflows/check-chart-updates.yml`: add `schema-registry` to the matrix,
  alphabetically. The job warns and skips when upstream has no GitHub release yet, so
  adding it is safe.
- `AGENTS.md` (step agents must not edit it; a plan-mode agent applies this on the plan
  branch, requested via `[plan-update]`):
  - Add `schema-registry` to the chart list (count 32 total: 31 application + 1 library).
  - Note it in the Pod Scheduling coverage numbers (`deployment.*` prefix).
  - Delete the "In-flight: schema-registry chart" section.
- Run `./build.sh`, `./lint.sh` and `./eval.sh` from the repo root. All must pass,
  `schema-registry` included.

Acceptance:
- All three scripts pass.
- `git status` shows no `Chart.lock` or `charts/schema-registry/charts/` tracked.
- The PR description tells the maintainer to apply a semver label (`minor` suggested). For
  a chart new on `main`, the `chart-version` job may bump `0.0.1`: say so in the PR so the
  maintainer can check the resulting version.
