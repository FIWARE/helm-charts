
{{/* vim: set filetype=mustache: */}}
{{/*
tm-forum-api-specific helpers.

Four of the five helpers in this file are now thin wrappers around the
matching `fiwareCommon.*` helper from the `common` library chart (see
charts/common/templates/*.tpl). The wrappers exist so that:

  * Any external umbrella chart that already imports e.g.
    `include "tmforum.fullname" .` keeps working — no external
    breaking change.
  * The bodies stay in lock-step with the rest of the FIWARE charts,
    because there is exactly one implementation of each helper (in
    `common`).

The `tmforum` prefix is intentionally different from the chart name
`tm-forum-api` and is preserved as-is (see docs/common-chart.md
"Non-goals: Changing chart prefixes").

`tmforum.labels` is intentionally kept as a chart-local 3-label
subset (helm.sh/chart, app.kubernetes.io/version,
app.kubernetes.io/managed-by) and does NOT delegate to
`fiwareCommon.labels.standard`.

Rationale: `fiwareCommon.labels.standard` emits the canonical 5-label set
(adds `app.kubernetes.io/name` + `app.kubernetes.io/instance`).
tm-forum-api's `templates/deployment.yaml`, `templates/service.yaml`,
`templates/deploy-all-in-one.yaml`, `templates/envoy.yaml`, and
`templates/envoy-service.yaml` already emit
`app.kubernetes.io/name: <fullname>-<api-name>` and
`app.kubernetes.io/instance: <release>` explicitly per-API _and_ then
include `tmforum.labels` immediately after. Switching `tmforum.labels`
to the 5-label set would yield duplicate map keys whose last-wins
semantics would override the per-API name with the chart-level name
and break selector matching across all per-API Deployments. The body
below therefore stays the original 3-label subset, while still
delegating its `helm.sh/chart` line to `fiwareCommon.names.chart` via
`tmforum.chart` (also a wrapper). See docs/common-chart.md
"Consumer-chart migration pattern" for the multi-component caveat.
*/}}

{{/*
Expand the name of the chart. Delegates to `fiwareCommon.names.name`.
*/}}
{{- define "tmforum.name" -}}
{{- include "fiwareCommon.names.name" . -}}
{{- end -}}

{{/*
Create a default fully qualified app name. Delegates to
`fiwareCommon.names.fullname`.
*/}}
{{- define "tmforum.fullname" -}}
{{- include "fiwareCommon.names.fullname" . -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label. Delegates to
`fiwareCommon.names.chart`.
*/}}
{{- define "tmforum.chart" -}}
{{- include "fiwareCommon.names.chart" . -}}
{{- end -}}

{{/*
Create the name of the service account to use. Delegates to
`fiwareCommon.serviceAccount.name`.
*/}}
{{- define "tmforum.serviceAccountName" -}}
{{- include "fiwareCommon.serviceAccount.name" . -}}
{{- end -}}

{{/*
Common labels — chart-local 3-label subset (see top-of-file rationale).
The `helm.sh/chart` value is sourced from `tmforum.chart`, which is a
wrapper around `fiwareCommon.names.chart`, so the canonical chart-and-version
formatting still lives in the `common` library chart.
*/}}
{{- define "tmforum.labels" -}}
helm.sh/chart: {{ include "tmforum.chart" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
tmf-ui: the endpoint its proxy is fixed to. The all-in-one on the pod's own loopback when the ui is
its sidecar, the apiProxy (envoy) otherwise - the only single origin a split deployment has.
*/}}
{{- define "tmforum.ui.endpoint" -}}
{{- if .Values.ui.endpoint -}}
{{- .Values.ui.endpoint -}}
{{- else if .Values.allInOne.enabled -}}
{{- printf "http://localhost:%v" .Values.defaultConfig.port -}}
{{- else -}}
{{- printf "http://%s:%v" (.Values.apiProxy.service.nameOverride | default (printf "%s-envoy" (include "tmforum.fullname" .))) .Values.apiProxy.service.port -}}
{{- end -}}
{{- end -}}

{{/*
tmf-ui: fail early on a configuration that renders but cannot work.
*/}}
{{- define "tmforum.ui.validate" -}}
{{- if and (not .Values.allInOne.enabled) (not .Values.apiProxy.enabled) (not .Values.ui.endpoint) -}}
{{- fail "ui.enabled requires allInOne.enabled or apiProxy.enabled: the ui reads all apis from a single origin (or set ui.endpoint)" -}}
{{- end -}}
{{- if and .Values.allInOne.enabled (has (int .Values.ui.port) (list (int .Values.defaultConfig.port) (int .Values.defaultConfig.endpointsPort))) -}}
{{- fail (printf "ui.port %v clashes with the all-in-one in the same pod: choose one other than defaultConfig.port and defaultConfig.endpointsPort" .Values.ui.port) -}}
{{- end -}}
{{- end -}}

{{/*
tmf-ui: the container, the same as a sidecar of the all-in-one or in a deployment of its own.
*/}}
{{- define "tmforum.ui.container" -}}
- name: ui
  imagePullPolicy: {{ .Values.ui.image.pullPolicy }}
  image: "{{ .Values.ui.image.repository }}:{{ .Values.ui.image.tag | default .Chart.AppVersion }}"
  ports:
    - name: http-ui
      containerPort: {{ .Values.ui.port }}
      protocol: TCP
  livenessProbe:
    httpGet:
      path: /healthz
      port: http-ui
  readinessProbe:
    httpGet:
      path: /healthz
      port: http-ui
  env:
    - name: PORT
      value: {{ .Values.ui.port | quote }}
    - name: TMF_ENDPOINT
      value: {{ include "tmforum.ui.endpoint" . | quote }}
    {{- with .Values.ui.additionalEnvVars }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
  {{- with .Values.ui.resources }}
  resources:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end -}}

{{/*
Access-policy filter: the ACCESS_POLICY_* env entries for defaultConfig.accessPolicy, nothing unless enabled.
Unset keys are skipped so the app default applies; `false` is rendered. Takes the root context.
*/}}
{{- define "tmforum.accessPolicy.env" -}}
{{- $accessPolicy := .Values.defaultConfig.accessPolicy | default dict -}}
{{- if eq (toString $accessPolicy.enabled) "true" -}}
{{- $envNames := dict
  "mode" "ACCESS_POLICY_MODE"
  "defaultDecision" "ACCESS_POLICY_DEFAULT_DECISION"
  "legacyBindings" "ACCESS_POLICY_LEGACY_BINDINGS"
  "pdp.url" "ACCESS_POLICY_PDP_URL"
  "pdp.path" "ACCESS_POLICY_PDP_PATH"
  "pdp.timeout" "ACCESS_POLICY_PDP_TIMEOUT"
  "jwt.jwksUri" "ACCESS_POLICY_JWT_JWKS_URI"
  "jwt.issuer" "ACCESS_POLICY_JWT_ISSUER"
  "jwt.audience" "ACCESS_POLICY_JWT_AUDIENCE"
  "jwt.identityClaim" "ACCESS_POLICY_JWT_IDENTITY_CLAIM"
  "audit.enabled" "ACCESS_POLICY_AUDIT_ENABLED"
  "audit.listDetail" "ACCESS_POLICY_AUDIT_LIST_DETAIL" -}}
- name: ACCESS_POLICY_ENABLED
  value: "true"
{{- include "tmforum.env.fromPaths" (dict "values" $accessPolicy "envNames" $envNames) }}
{{- end -}}
{{- end -}}

{{/*
Env entries, each preceded by a newline, for the set leaves of `values` named in `envNames` (dotted path -> env name).
Unset leaves are skipped, `false` is rendered, whole-number floats render as integers. With a non-empty `secretName`,
`secretEnvNames` (path of a Secret key -> env name) adds secretKeyRef entries.
Takes `dict "values" "envNames" ["secretName" "secretEnvNames"]`.
*/}}
{{- define "tmforum.env.fromPaths" -}}
{{- $values := .values -}}
{{- $secretName := .secretName -}}
{{- $groups := list (dict "envNames" .envNames) -}}
{{- if $secretName -}}
{{- $groups = append $groups (dict "envNames" (.secretEnvNames | default dict) "fromSecret" true) -}}
{{- end -}}
{{- range $group := $groups }}
{{- range $path, $envName := $group.envNames }}
{{- $value := $values }}
{{- range $key := splitList "." $path }}
{{- if kindIs "map" $value }}
{{- $value = index $value $key }}
{{- else }}
{{- $value = "" }}
{{- end }}
{{- end }}
{{- /* values files yield float64 for whole numbers; %v would print 1000000 as 1e+06 */}}
{{- if and (kindIs "float64" $value) (eq $value (floor $value)) }}
{{- $value = int64 $value }}
{{- end }}
{{- if and (not (kindIs "invalid" $value)) (ne (toString $value) "") }}
- name: {{ $envName }}
{{- if $group.fromSecret }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName | quote }}
      key: {{ $value | quote }}
{{- else }}
  value: {{ $value | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Storage backend of the api: `apis[].storageBackend`, else `defaultConfig.storageBackend`, else "". Fails on an unknown
backend, or when defaultConfig.environments names a different one (the app aborts on two). Takes `dict "root" "api"`.
*/}}
{{- define "tmforum.storage.backend" -}}
{{- $backends := list "postgresql" "orion-ld" "scorpio" -}}
{{- $backend := .api.storageBackend | default .root.Values.defaultConfig.storageBackend | default "" | toString -}}
{{- if $backend -}}
{{- if not (has $backend $backends) -}}
{{- fail (printf "storageBackend %q is not one of: %s" $backend (join ", " $backends)) -}}
{{- end -}}
{{- range $environment := .root.Values.defaultConfig.environments | default list -}}
{{- if and (has $environment $backends) (ne $environment $backend) -}}
{{- fail (printf "storageBackend %q conflicts with %q in defaultConfig.environments: tmforum-api accepts only one storage backend" $backend $environment) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $backend -}}
{{- end -}}

{{/*
MICRONAUT_ENVIRONMENTS value: the cache env (`redis` or `in-memory`), the storage backend, then defaultConfig.environments,
deduplicated. Takes `dict "root" "api"`.
*/}}
{{- define "tmforum.micronautEnvironments" -}}
{{- $cache := "in-memory" -}}
{{- if .root.Values.redis.enabled -}}
{{- $cache = "redis" -}}
{{- end -}}
{{- concat (list $cache) (compact (list (include "tmforum.storage.backend" .))) (.root.Values.defaultConfig.environments | default list) | uniq | join "," -}}
{{- end -}}

{{/*
POSTGRES_* env entries and the outbox lease, nothing unless the storage backend is `postgresql`. `apis[].postgresql` is merged over
defaultConfig.postgresql; password, and user if `userKey` is set, come from `existingSecret`. Takes `dict "root" "api"`.
*/}}
{{- define "tmforum.postgresql.env" -}}
{{- if eq (include "tmforum.storage.backend" .) "postgresql" -}}
{{- $postgresql := merge (deepCopy (.api.postgresql | default dict)) (deepCopy (.root.Values.defaultConfig.postgresql | default dict)) -}}
{{- if and $postgresql.userKey (not $postgresql.existingSecret) -}}
{{- fail "postgresql.userKey requires postgresql.existingSecret: the user is read from that Secret" -}}
{{- end -}}
{{- $envNames := dict
  "host" "POSTGRES_HOST"
  "port" "POSTGRES_PORT"
  "database" "POSTGRES_DB"
  "pool.initialSize" "POSTGRES_POOL_INITIAL_SIZE"
  "pool.maxSize" "POSTGRES_POOL_MAX_SIZE"
  "pool.maxAcquireTime" "POSTGRES_POOL_MAX_ACQUIRE_TIME"
  "pool.maxCreateConnectionTime" "POSTGRES_POOL_MAX_CREATE_CONNECTION_TIME"
  "statementTimeout" "POSTGRES_STATEMENT_TIMEOUT"
  "outboxLease" "TMFORUM_OUTBOX_LEASE" -}}
{{- $secretEnvNames := dict "passwordKey" "POSTGRES_PASSWORD" -}}
{{- if $postgresql.userKey -}}
{{- $_ := set $secretEnvNames "userKey" "POSTGRES_USER" -}}
{{- else -}}
{{- $_ := set $envNames "user" "POSTGRES_USER" -}}
{{- end -}}
{{- include "tmforum.env.fromPaths" (dict "values" $postgresql "envNames" $envNames "secretName" $postgresql.existingSecret "secretEnvNames" $secretEnvNames) | trim -}}
{{- end -}}
{{- end -}}
