# FIWARE helm-charts

## Overview
Monorepo of 25+ Helm charts for FIWARE Generic Enablers (Orion-LD, Keyrock, Scorpio,
Mintaka, VCVerifier, TM Forum API, etc.). Published to
https://fiware.github.io/helm-charts and indexed on Artifact Hub.

## Tech Stack
- Packaging: Helm 3 (`apiVersion: v2`)
- Templating: Go templates / Sprig (`.tpl`, `.yaml` under `templates/`)
- Validation: `helm lint`, `helm template | kubeconform -strict -ignore-missing-schemas`
- CI: GitHub Actions (Chart Test workflow)

## Project Structure
```
./
├── charts/                       # one directory per chart
│   ├── <chart>/
│   │   ├── Chart.yaml            # apiVersion v2, name, version, appVersion
│   │   ├── values.yaml
│   │   ├── values.schema.json    # optional, only orion today
│   │   ├── README.md             # usually generated from values
│   │   └── templates/
│   │       ├── _helpers.tpl      # <chart>.name / .fullname / .chart /
│   │       │                     #   .serviceAccountName / .labels / .secretName
│   │       ├── deployment.yaml   # or statefulset.yaml
│   │       ├── deployment-hpa.yaml
│   │       ├── service.yaml
│   │       ├── serviceaccount.yaml
│   │       ├── ingress.yaml
│   │       ├── route.yaml        # OpenShift Route
│   │       ├── secret.yaml
│   │       └── NOTES.txt
├── build.sh                      # helm dependency update across all charts
├── lint.sh                       # helm lint across all charts
└── eval.sh                       # helm template | kubeconform across all charts
```

Charts in the repo (as of 2026-12): api-umbrella, apollo, bae-activation-service,
business-api-ecosystem, canis-major, common (library), consent-facade, consent-manager,
consent-owner-resolver, contract-management, credentials-config-service, did-helper,
dsba-pdp, dsc-consent-manager, dss-validation-service, endpoint-auth-service,
fdsc-dashboard, fdsc-edc, iotagent-json, iotagent-ul, ishare-satellite, keyrock, mintaka,
odrl-pap, onboarding-portal, orion, schema-registry, scorpio-broker, scorpio-broker-aaio,
tm-forum-api, trusted-issuers-list, trusted-issuers-registry, vcverifier
(33 total, 32 application + 1 library).

## Build & Test
```bash
./build.sh                            # helm dependency update for every chart
./lint.sh                             # helm lint every chart (exits non-zero on failure)
./eval.sh                             # helm template | kubeconform -strict
helm lint charts/<chart>              # single-chart lint
helm template charts/<chart>          # render single chart to stdout
helm template charts/<chart> | kubeconform -strict -ignore-missing-schemas
```

## Key Conventions
- Helper names are namespaced by chart: `{{ include "<chart>.fullname" . }}`,
  `<chart>.name`, `<chart>.chart`, `<chart>.labels`, `<chart>.serviceAccountName`,
  `<chart>.secretName`.
- Names are capped with `| trunc 63 | trimSuffix "-"` (DNS 1123 label limit).
- `fullname` pattern: honours `.Values.fullnameOverride`; otherwise
  `printf "%s-%s" .Release.Name $name` unless the release name already contains the
  chart name.
- Standard labels emitted: `app.kubernetes.io/name`, `helm.sh/chart`,
  `app.kubernetes.io/instance`, `app.kubernetes.io/version` (if `.Chart.AppVersion`),
  `app.kubernetes.io/managed-by`.
- `namespace: {{ $.Release.Namespace | quote }}` is used explicitly on most resources.
- Ingress uses `networking.k8s.io/v1` (keyrock still branches on
  `semverCompare ">=1.14-0"`).
- OpenShift Route (`route.openshift.io/v1`) is rendered behind `.Values.route.enabled`.
- HPA uses `apiVersion: autoscaling/{{ .Values.autoscaling.apiVersion }}` gated by
  `.Values.autoscaling.enabled`.
- Secrets: `<chart>.secretName` returns `.Values.*.existingSecret` if provided,
  otherwise falls back to `<chart>.fullname`.
- ServiceAccount created only when `.Values.serviceAccount.create` is true.
- `Chart.yaml` annotation `charts.openshift.io/name` is used where charts ship an
  OpenShift route.
- Migrated charts depend on `common` (`version: "0.1.2"`, a few on `0.1.3`; repo
  `https://fiware.github.io/helm-charts`). Its helpers are prefixed `fiwareCommon.*`
  (`names.{name,fullname,chart}`, `labels.{standard,matchLabels}`, `serviceAccount.{name,tpl}`,
  `secrets.name`, `images.{image,pullPolicy,pullSecrets}`, `service.tpl` (multi-port;
  `nameOverride` accepted but ignored in 0.1.2, so a second Service needing its own name
  is hand-rolled), `ingress.tpl`, `route.tpl`, `hpa.tpl` (takes a `metrics` list),
  `secret.tpl`). Chart `_helpers.tpl` keeps thin `<chart>.*` wrappers over them; standard
  templates are a single `include` each. Reference: `charts/consent-manager/templates/`.
- Doc-comment density: one `{{/* ... */}}` block above each `define` in `_helpers.tpl`
  (1-6 lines); templates themselves are mostly uncommented. `values.yaml` uses helm-docs
  `# --` one-liners per key, sometimes with a `# ref:` line.

## Pod Scheduling Fields
- Scheduling fields live in each workload template's podSpec, never in the `common` library
  chart: `docs/common-chart.md` lists "Rewriting Deployment / StatefulSet bodies into a
  shared template" as an explicit non-goal (variation across env vars, volume mounts,
  probes, init containers and sidecars is too high to share at the YAML level).
- Coverage: 45 workload templates (Deployment/StatefulSet/DaemonSet) across 30 charts. 33 of
  them, in 29 charts, carry a scheduling block; the other 12 carry none.
- Fields in those 33: `nodeSelector`, `affinity`, `tolerations`, plus `priorityClassName` and
  `topologySpreadConstraints`.
- Always gate with `{{- with }}`, never a bare `if` plus interpolation. An unset value (`""`,
  `[]`, `{}`) then renders nothing, which preserves the repo's guiding rule that the
  render-diff against the previous chart version is empty for existing releases.
- The value prefix is whatever the chart already uses for `nodeSelector`. Do not normalise
  it: "Normalising value keys" is a declared non-goal in `docs/common-chart.md`.
  - `deployment.*` — 21 charts (majority)
  - root `.Values.*` — `did-helper`, `onboarding-portal`, `scorpio-broker-aaio`
  - `statefulset.*` — `keyrock`
  - `configService.*` / `ishare.*` / `sidecarInjector.*` — `endpoint-auth-service`
  - `bizEcosystemChargingBackend.deployment.*` / `bizEcosystemLogicProxy.statefulset.*` —
    `business-api-ecosystem`
  - `defaultConfig.*`, overridable per entry of `apis[]` — `tm-forum-api`
  - `deployment.<name>.*`, a map ranged over — `fdsc-edc`
- Canonical block (30 of the 33 templates), e.g. `charts/vcverifier/templates/deployment.yaml`:
```gotemplate
      {{- with .Values.deployment.priorityClassName }}
      priorityClassName: {{ . }}
      {{- end }}
      {{- with .Values.deployment.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
```
- Two charts deviate and must keep their local style:
  - `tm-forum-api` — podSpec sits inside a `range`, so it uses `$` and doubles the guard:
    `{{- if $.Values.defaultConfig.X }}` wrapping `{{- with $.Values.defaultConfig.X }}`.
    `deployment.yaml` additionally supports a per-API override, `{{- if .X }}` /
    `{{- else if $.Values.defaultConfig.X }}`.
  - `fdsc-edc/templates/deployment.yaml` — ranges `.Values.deployment` as a map and reads
    `$cfg.deployment.*`, not `.Values.*`.
- Templates with no scheduling block at all, out of scope unless deliberately extended:
  - `scorpio-broker` — all 10 component deployments. Its `README.md` documents
    `<component>.nodeSelector` but no template renders it: documented-vs-implemented gap.
  - `orion/templates/deployment-mongo.yaml`
  - `tm-forum-api/templates/envoy.yaml` — `values.yaml` declares
    `apiProxy.nodeSelector` / `.tolerations` / `.affinity` (L239-245) and the template
    ignores all three. Pre-existing bug, track separately.
  - The 5 Jobs (`vcverifier`, `credentials-config-service`, `trusted-issuers-list`,
    `keyrock`, `orion`).
- `topologySpreadConstraints` is GA since k8s 1.19 and charts declare either
  `kubeVersion: '>= 1.19-0'` (14 charts) or nothing, so it needs no version gate.

## CI/CD Workflows
Version bump and publishing use the reusable workflows of
[FIWARE/github-workflows](https://github.com/FIWARE/github-workflows).
- `.github/workflows/check.yml` — PR checks: lint, eval (kubeconform), common-tests, then
  `chart-version` (`chart-pr.yml`): requires the `major`/`minor`/`patch` label, bumps every
  changed chart from its version on `main` and regenerates its README with helm-docs
- `.github/workflows/release.yml` — on push to `main` (`chart-release.yml`): fails if a
  changed chart has no new version, then publishes to GitHub Pages (chart-releaser) and to
  `oci://quay.io/fiware/helm-charts`
- `.github/workflows/check-chart-updates.yml` — weekly cron checking upstream releases
  and opening appVersion PRs (charts listed in its matrix)
- `.github/actions/bump-chart-version/` — composite action the appVersion bot bumps with
- Helm version pinned in CI: `4.0.4` (env var `HELM_VERSION` in `check.yml`,
  `helm-version` in `release.yml`)

## Important Files
- `charts/orion/templates/_helpers.tpl` — canonical helper pattern
- `charts/keyrock/templates/_helpers.tpl` — includes `existingSecret` + `certSecret`
  helpers
- `charts/scorpio-broker/templates/` — multi-service chart with per-component
  deployments/services/HPAs (good test case for helpers that take a component name)
- `charts/common/` — library chart (`type: library`) used as dependency by all charts
- `build.sh`, `lint.sh`, `eval.sh` — CI entry points, must keep passing after changes
- `.github/workflows/release.yml` — chart publishing (GitHub Pages and OCI)
- `.github/workflows/check.yml` — PR validation workflow

## tm-forum-api specifics
- Two workload templates: `deployment.yaml` (one Deployment per entry of `apis[]`, inside a
  `range`, so root values are `$.Values.*`, and many keys have a per-API `.X` override) and
  `deploy-all-in-one.yaml` (`allInOne.enabled`). Env changes go into BOTH.
- Optional values are gated with a doubled `{{- if X }}{{- with X }}`. That drops booleans set to
  `false`. For an optional bool, gate on definedness:
  `and (not (kindIs "invalid" $v)) (ne (toString $v) "")`.
- `MICRONAUT_ENVIRONMENTS` is chart-rendered by `tmforum.micronautEnvironments`: the cache environment
  (`redis` or `in-memory` from `redis.enabled`), then the storage backend, then
  `defaultConfig.environments`, deduplicated.
- Storage backend: `defaultConfig.storageBackend`, default `scorpio`, overridable per entry of `apis[]`,
  resolved by `tmforum.storage.backend`. It `fail`s on an unknown backend and when
  `defaultConfig.environments` names a different one. `postgresql` suppresses the broker env
  (`MICRONAUT_HTTP_SERVICES_{READ_TIMEOUT,NGSI_*,NGSIHEALTH_*}`, `ENDPOINTS_HEALTH_BROKER_*`) and renders
  `tmforum.postgresql.env` instead (`POSTGRES_*`, `TMFORUM_OUTBOX_LEASE`; password and optionally user from
  `postgresql.existingSecret`). `storageBackend: ""` names none, the pre-0.21.0 render. Naming a backend
  activates the app's profile for it, so `scorpio` brings its query dialect, which on Scorpio < 6 needs
  `defaultConfig.replaceOnUpdate: false` - that profile is in 2.x images too.
- Env entries from a values tree come from `tmforum.env.fromPaths` (dotted path -> env name, unset leaves
  skipped, `false` rendered, whole floats as integers, optional `secretKeyRef` group); `accessPolicy` and
  `postgresql` both use it.
- Render tests: `bash scripts/test-tm-forum-api.sh` checks the fixtures in `charts/tm-forum-api/ci/`
  against an expectations table and the `fail` messages; CI runs it in `check.yml`.
- `CHANGELOG.md` is hand-written, one `## <version>` section per release.
- The app's config classes live upstream in FIWARE/tmforum-api, e.g.
  `access-policy/src/main/java/org/fiware/tmforum/accesspolicy/AccessPolicyProperties.java`.
