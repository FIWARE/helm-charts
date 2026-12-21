# Implementation Plan: [HELM] Chart gaps blocking the TMForum access-policy integration

## Overview
Close the three `tm-forum-api` gaps that stop the Data Space Connector from enabling the
TMForum access-policy filter through values alone. The work: make `defaultConfig.replaceOnUpdate`
and `prometheus.enabled` settable to `false`, add a `defaultConfig.environments` list appended to `MICRONAUT_ENVIRONMENTS`,
add a `defaultConfig.accessPolicy` block that renders the `ACCESS_POLICY_*` env vars, and add
`defaultConfig.envFrom`. Every change is additive. With default values the render must be
byte-identical to `main` (chart 0.20.0).

Gap 4 (`odrl-pap` appVersion 2.0.1 and a `decentralized-iam` release that pulls it) has no code
step here. The bump is already on upstream branch `chore/update-odrl-pap-2.0.1` (chart 2.11.9),
waiting for a maintainer to merge it. `decentralized-iam` lives outside this repo. Step 5 records
both as external follow-ups.

Ground rules for every step (see `AGENTS.md`):
- Only touch `charts/tm-forum-api/` (plus `AGENTS.md` in Step 5). Keep the chart's local style:
  `$.Values.defaultConfig.*` inside the `range`, and the doubled `if`/`with` guard.
- Do NOT edit `Chart.yaml` `version` or `README.md`. The `chart-version` job bumps
  0.20.0 → 0.21.0 (PR label `minor`) and regenerates the README with helm-docs.
- New `values.yaml` keys get a helm-docs `# --` one-liner. Do not quote app defaults in
  values: an empty or null key means "leave the app default alone", so the chart never drifts
  from `AccessPolicyProperties`.
- Each step adds its bullet under a single `## 0.21.0` heading at the top of
  `charts/tm-forum-api/CHANGELOG.md` (Step 1 creates the heading). Match the existing entry style.
- Render-diff check for each step, run from the repo root:
  ```bash
  git worktree add /tmp/main main && (cd /tmp/main/charts/tm-forum-api && helm dependency build)
  for f in "" "--set allInOne.enabled=true" "--set redis.enabled=true"; do
    diff <(helm template t /tmp/main/charts/tm-forum-api $f) <(helm template t charts/tm-forum-api $f)
  done   # must print nothing
  ```
  Then run `helm lint charts/tm-forum-api` and
  `helm template charts/tm-forum-api | kubeconform -strict -ignore-missing-schemas`.

## Steps

### Step 1: Gate optional bools (`GENERAL_REPLACE_ON_UPDATE`, `MICRONAUT_METRICS_ENABLED`) on definedness
Files: `charts/tm-forum-api/templates/deployment.yaml` (~L231),
`charts/tm-forum-api/templates/deploy-all-in-one.yaml` (~L130), `CHANGELOG.md`.

- Replace `{{- if $.Values.defaultConfig.replaceOnUpdate }}` in both templates with a definedness
  check. It must also skip an empty string, so a blank `replaceOnUpdate: ""` keeps rendering nothing:
  ```gotemplate
  {{- $replaceOnUpdate := $.Values.defaultConfig.replaceOnUpdate }}
  {{- if and (not (kindIs "invalid" $replaceOnUpdate)) (ne (toString $replaceOnUpdate) "") }}
  - name: GENERAL_REPLACE_ON_UPDATE
    value: {{ $replaceOnUpdate | quote }}
  {{- end }}
  ```
- Leave the `values.yaml` default as is (null, L206). Update its comment to say that unset keeps
  the app/profile default, and that `false` is rendered (needed on Scorpio < 6 with
  `application-scorpio.yaml`).
- Apply the same definedness gate to `MICRONAUT_METRICS_ENABLED`. It is gated on truth today:
  `deployment.yaml` L159-167 (`{{- if .prometheus.enabled }}` / `{{- else if
  $.Values.defaultConfig.prometheus.enabled }}`) and `deploy-all-in-one.yaml` L88. So
  `prometheus.enabled: false` drops the variable and Micronaut keeps metrics on, while the pod
  annotation says `prometheus.io/scrape: "false"`. In `deployment.yaml` the per-API value wins when
  it is defined (including `false`), otherwise fall back to `defaultConfig.prometheus.enabled`; a
  per-API `prometheus` map without `enabled` must fall back too, not render nothing. The default
  (`true`) still renders `value: "true"`, so the default render is unchanged. The CHANGELOG entry
  states that `prometheus.enabled: false` now actually disables metrics.
- Then audit every remaining `if $.Values.defaultConfig.*` / `if .<key>` gate in both templates.
  For each, check whether the value is passed through to the app (env var, annotation, arg) and
  whether `false` or `0` is a meaningful setting; if so, it needs the definedness gate as well.
  Gates that switch a whole feature or resource on and off may stay truthy. Record each gate and
  the decision taken in the PR body.
- Acceptance: the default render-diff is empty. `--set defaultConfig.replaceOnUpdate=false` renders
  `value: "false"`, and `=true` renders `"true"`; `--set defaultConfig.prometheus.enabled=false`
  renders `MICRONAUT_METRICS_ENABLED="false"`. All checked in split mode and with
  `--set allInOne.enabled=true`; in split mode also check a per-API `prometheus.enabled: false`
  override (values file with one `apis[]` entry).

### Step 2: Add `defaultConfig.environments` appended to `MICRONAUT_ENVIRONMENTS`
Files: `values.yaml`, `templates/deployment.yaml` (~L236/L249),
`templates/deploy-all-in-one.yaml` (~L135/L148), `CHANGELOG.md`.

- `values.yaml`: add `environments: []` under `defaultConfig`, next to `replaceOnUpdate`. The
  comment: additional Micronaut environments appended after the cache environment the chart picks
  (`redis` or `in-memory`), e.g. `scorpio`, `orion-ld` or `postgresql`. tmforum-api 3.x aborts
  startup when broker settings are configured and no backend environment is named.
- Templates: build the value once per branch, e.g.
  `{{ join "," (concat (list "redis") ($.Values.defaultConfig.environments | default list)) }}`
  (`"in-memory"` in the else branch). Leave it **unquoted**, so an empty list renders exactly
  `value: redis` / `value: in-memory`, the same bytes as today. Optionally de-duplicate with `uniq`
  so a user listing `redis` again does not repeat it.
- No per-API override (`.environments`). One pod has one backend, and the existing
  `replaceOnUpdate`/`countHeader` keys are not overridable per API either.
- Acceptance: the default render-diff is empty, with and without `redis.enabled`.
  `--set 'defaultConfig.environments={scorpio}'` renders `in-memory,scorpio`, and `redis,scorpio`
  with `redis.enabled=true`, in both templates. There is still exactly one `MICRONAUT_ENVIRONMENTS`
  entry per container.

### Step 3: Add the `defaultConfig.accessPolicy` block
Files: `values.yaml`, `templates/_helpers.tpl`, `templates/deployment.yaml`,
`templates/deploy-all-in-one.yaml`, `CHANGELOG.md`.

- `values.yaml`: add the block under `defaultConfig`, shaped like the app's `access-policy` tree
  (FIWARE/tmforum-api 3.1.0,
  `access-policy/src/main/java/org/fiware/tmforum/accesspolicy/AccessPolicyProperties.java`):
  ```yaml
  accessPolicy:
    enabled: false
    mode:             # enforce | observe (app default enforce)
    defaultDecision:  # allow | deny (app default allow)
    legacyBindings:   # app default TRUE (the ticket sketch says false, which is wrong for the app)
    pdp:
      url: ""
      path:           # app default /validate
      timeout:        # app default 2s
    jwt:
      jwksUri: ""
      issuer: ""
      audience: ""
      identityClaim:  # app default verifiableCredential.issuer
    audit:
      enabled:        # app default false
      listDetail:     # summary | denied | all (app default summary)
  ```
  Give each key a `# --` one-liner that states the app default. Unset keys are not rendered, so the
  app default applies.
- `_helpers.tpl`: add `define "tmforum.accessPolicy.env"`, taking the root context (`$`), with a 1-2
  line `{{/* */}}` comment like its neighbours. It renders nothing unless `accessPolicy.enabled` is
  true. Otherwise it emits `ACCESS_POLICY_ENABLED: "true"` (lowercase: the app's `@Requires` gate
  compares the raw string) plus one entry per set key:
  `ACCESS_POLICY_MODE`, `_DEFAULT_DECISION`, `_LEGACY_BINDINGS`, `_PDP_URL`, `_PDP_PATH`,
  `_PDP_TIMEOUT`, `_JWT_JWKS_URI`, `_JWT_ISSUER`, `_JWT_AUDIENCE`, `_JWT_IDENTITY_CLAIM`,
  `_AUDIT_ENABLED`, `_AUDIT_LIST_DETAIL`. All values are `| quote`d. Use `with` for strings. Use the
  Step 1 definedness pattern for the booleans (`legacyBindings`, `audit.enabled`), so `false` is
  rendered. Keep the env-var names as named data in one place, e.g. a dict that maps the value path
  to the env name and is ranged over, rather than 13 copy-pasted blocks.
- Both templates: include the helper in the `env:` list, placed before the `additionalEnvVars`
  block. Do NOT write `include ... | nindent 12` directly: `nindent` on an empty string still emits
  a newline plus 12 spaces, so the default render would gain a whitespace-only line. Use a pattern
  that emits nothing when the helper is empty (verified with `helm template`):
  ```gotemplate
  {{- with include "tmforum.accessPolicy.env" $ }}
  {{- . | nindent 12 }}
  {{- end }}
  ```
- Overriding is done through the values, not through duplicate env names. Helm's strategic-merge
  patch keys `env` by `name`, so two entries with the same name get lost or flap on upgrade, and
  newer API servers warn about them. State in the `values.yaml` comment and in the CHANGELOG entry
  (Steps 1 and 3) that a variable now set through `replaceOnUpdate`, `prometheus.enabled` or
  `accessPolicy` must be removed from `additionalEnvVars`. The connector's current overlay sets
  `ACCESS_POLICY_*` and `GENERAL_REPLACE_ON_UPDATE` there, so this is the migration note it needs.
- Do not add a render-time `required`/`fail` for a missing `pdp.url`. The app's
  `AccessPolicyConfigurationGuard` already rejects bad combinations at startup, and `./eval.sh` must
  keep rendering with the defaults.
- Acceptance: the default render-diff is empty.
  `--set defaultConfig.accessPolicy.enabled=true` renders only `ACCESS_POLICY_ENABLED="true"`.
  Setting every key (including `legacyBindings=false` and `audit.enabled=false`) renders all 13
  vars, in split mode and all-in-one, and the default `API_EXTENSION_ENABLED` from
  `additionalEnvVars` is still present.

### Step 4: Add `defaultConfig.envFrom`
Files: `values.yaml`, `templates/deployment.yaml`, `templates/deploy-all-in-one.yaml`,
`CHANGELOG.md`.

- `values.yaml`: `envFrom: []` under `defaultConfig`, next to `additionalEnvVars`. The comment:
  `configMapRef`/`secretRef` sources for the tmforum container. Explicit `env` entries win on name
  clashes (Kubernetes semantics), so chart-rendered settings override them. Its purpose is to let
  an umbrella chart supply settings, e.g. further `ACCESS_POLICY_*` keys, from a ConfigMap it owns.
- Templates: render `envFrom:` as a sibling of `env:` on the tmforum container only (not the `ui`
  sidecar or the envoy proxy), using the chart's doubled guard:
  `{{- if $.Values.defaultConfig.envFrom }}{{- with ... }} envFrom: {{- toYaml . | nindent 12 }}`.
  In `deployment.yaml`, mirror the per-API override `additionalEnvVars` already has there:
  `{{- if .envFrom }}` / `{{- else if $.Values.defaultConfig.envFrom }}`.
- Acceptance: the default render-diff is empty.
  `--set 'defaultConfig.envFrom[0].configMapRef.name=x'` renders a valid `envFrom` in both
  templates, and kubeconform passes on that render.

### Step 5: End-to-end verification, docs, AGENTS.md cleanup
Files: `charts/tm-forum-api/README.md.gotmpl` (only if it has a hand-written section where a short
"Access policy" note fits; the values table itself is generated), `CHANGELOG.md` (finalise the
0.21.0 entry), `AGENTS.md`.

- Run the full acceptance matrix in one go and paste the summary into the PR body:
  1. Default values: render-diff against `main` is empty in split mode, all-in-one and redis.
  2. The connector scenario:
     `accessPolicy.enabled=true` + `pdp.url` + `jwt.jwksUri`, `replaceOnUpdate=false`,
     `environments={scorpio}`, all-in-one. The render contains `ACCESS_POLICY_*`,
     `GENERAL_REPLACE_ON_UPDATE="false"` and `MICRONAUT_ENVIRONMENTS=in-memory,scorpio`, and no
     `JAVA_TOOL_OPTIONS`. `additionalEnvVars` is left at its chart default.
  3. `./lint.sh` and `./eval.sh` pass (run `./build.sh` first if dependencies are missing).
- `AGENTS.md`: delete the "In-flight: TMForum access-policy values (ticket 218)" section. Step agents
  may not edit `AGENTS.md`, so this is handed to a plan-mode agent (flagged in the final Taiga comment).
- The PR body and the final Taiga comment must list the external follow-ups that are not done
  here: (a) merge and release FIWARE/helm-charts `chore/update-odrl-pap-2.0.1` (odrl-pap 2.11.9,
  appVersion 2.0.1); (b) a `decentralized-iam` release that depends on odrl-pap >= 2.11.9; (c) the
  connector then drops its `odrl-pap` image-tag pin, its `JAVA_TOOL_OPTIONS` and its restated
  `additionalEnvVars` from `k3s/access-policy-provider.yaml`, and bumps to tm-forum-api >= 0.21.0.
