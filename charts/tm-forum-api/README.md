# tm-forum-api

![Version: 0.21.1](https://img.shields.io/badge/Version-0.21.1-informational?style=flat-square) ![AppVersion: 3.1.2](https://img.shields.io/badge/AppVersion-3.1.2-informational?style=flat-square)
A Helm chart for running the FIWARE TMForum-APIs

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| wistefan | <stefan.wiedemann@seamware.com> |  |

## Individual Configuration

The chart deploys all configured APIs, using the same default-configuration for each of them to make the deployment easier. However, it also allows to overwrite
every configuration for the individual API as following:

While the default-config might set:
```yaml
  defaultConfig:
    replicaCount: 1
    image:
      # -- repository to get the container from
      repository: quay.io/wi_stefan
      # -- tag to be used, most of the time the apis will use the same version
      tag: 0.4.1
      # -- pull policy to be used
      pullPolicy: IfNotPresent
    # -- log level of the api
    logLevel: WARN
    # -- cache config for connecting the broker
    cache:
      # -- maximum size of the cache
      maximumSize: 1000
      # -- how fast should the cache entry expire after it was written?
      expireAfterWrite: 2s
```

Those values can be overwritten on an individual API level as following:

```yaml
apis:
  # uses the default
  - name: party-catalog
    image: tmforum-party-catalog
    basePath: /tmf-api/party/v4

  # customized
  - name: product-catalog
    image: tmforum-product-catalog
    basePath: /tmf-api/productCatalogManagement/v4
    replicaCount: 3
    image:
      repository: quay.io/my_own_repo
      tag: 1.2.3
      pullPolicy: Always
    logLevel: DEBUG
    cache:
      maximumSize: 3000
```
For all untouched values, the customized deployement will still use the defaults, while the explicitly set once are overwritten.

## UI

[tmf-ui](https://github.com/FIWARE/tmforum-api/tree/main/ui) is a read-only web browser for the APIs: it lists the
entities and follows the references between them as hyperlinks. It only ever issues `GET`. Enable it with
`ui.enabled: true`:

- With `allInOne.enabled: true` it runs as a **sidecar** of the all-in-one and reads from it on `localhost`.
- Otherwise it runs as a **deployment of its own** and reads through the `apiProxy`, which has to be enabled: the
  UI needs every API under a single origin. (`ui.endpoint` points it anywhere else.)

Either way it is reachable through the `<fullname>-ui` service:

```shell
kubectl port-forward svc/<fullname>-ui 8080:8080
# http://localhost:8080/
```

It has no authentication of its own: whoever reaches the service reads the APIs. Do not expose it publicly.
The `tmforum-ui` image is only published by tmforum-api releases newer than 1.18.6; until `appVersion` points at one,
set `ui.image.tag`.

In split mode the UI only finds the APIs at the base paths of the all-in-one: the default `party-role` base path
(`/tmf-api/partyRoleManagement/v4`) differs from it (`/tmf-api/partyRole/v4`), and `document-management` is not
deployed, so both show up as unreachable.

## Storage backend

tmforum-api 3.x stores its entities in exactly one backend, named through `defaultConfig.storageBackend`:

| `storageBackend` | Stores in |
|---|---|
| `postgresql` | an external PostgreSQL database, configured in `defaultConfig.postgresql` |
| `orion-ld` | an Orion-LD broker at `defaultConfig.ngsiLd.url` |
| `scorpio` | a Scorpio broker at `defaultConfig.ngsiLd.url` |

It defaults to `scorpio`, the backend this chart has always pointed at: with no backend named and an `ngsiLd.url`
other than `http://localhost:1026` (the shipped default is `http://context-broker:1026`), 3.x aborts at startup.

Naming a backend also activates the application's profile for it, which carries that backend's dialect. On
`scorpio` that dialect is the one Scorpio 6 needs, so a deployment against an older Scorpio - or one pinning a
tmforum-api image older than 3.x, where the profile is also present - sets `defaultConfig.replaceOnUpdate: false`
next to it. `storageBackend: ""` names no backend at all and renders exactly what chart versions before 0.21.0 did.

PostgreSQL. The chart does not deploy the database. The password, and optionally the user, is read from an existing
Secret:

```yaml
defaultConfig:
  storageBackend: postgresql
  postgresql:
    host: postgres.db.svc.cluster.local
    database: tmforum
    user: tmforum
    existingSecret: tmforum-postgres   # key `password`, see passwordKey / userKey
```

With `postgresql`, the `ngsiLd` settings and `health.broker` are ignored: none of the `MICRONAUT_HTTP_SERVICES_*`
or `ENDPOINTS_HEALTH_BROKER_*` variables is rendered. Unset keys of `postgresql` keep the app default, including
`outboxLease`, which bounds how long one instance may take to deliver a batch of the notification outbox.

NGSI-LD, e.g. Scorpio:

```yaml
defaultConfig:
  storageBackend: scorpio
  ngsiLd:
    url: http://scorpio:9090
```

Every entry of `apis[]` can set its own `storageBackend`. Its `postgresql` block is merged over
`defaultConfig.postgresql`, so e.g. only `database` can differ per API. The all-in-one uses `defaultConfig` only.

`defaultConfig.environments` still exists for other Micronaut environments. Rendering fails if it names a backend
other than `storageBackend`. Naming the same one is harmless. Do not set `POSTGRES_*` in `additionalEnvVars` as
well: a duplicate env name breaks the upgrade patch.

## Access policy

tmforum-api 3.1 can check every request against a policy decision point (e.g. the `odrl-pap` chart).
`defaultConfig.accessPolicy` renders its `ACCESS_POLICY_*` settings for every API and the all-in-one. Keys left
unset are not rendered, so the app default applies:

```yaml
defaultConfig:
  accessPolicy:
    enabled: true
    pdp:
      url: http://odrl-pap:8080
    jwt:
      jwksUri: http://verifier:3000/.well-known/jwks
```

Settings the block does not cover can come from a ConfigMap or Secret through `defaultConfig.envFrom`. Do not set
`ACCESS_POLICY_*` in `additionalEnvVars` as well: a duplicate env name breaks the upgrade patch.

## Source Code

* <https://github.com/FIWARE/tmforum-api>

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| allInOne.enabled | bool | `false` |  |
| allInOne.image.pullPolicy | string | `"IfNotPresent"` | pull policy to be used |
| allInOne.image.repository | string | `"quay.io/fiware/tmforum-all-in-one"` | repository to get the container from |
| allInOne.image.tag | string | `""` | overrides the image tag whose default is the chart appVersion |
| apiProxy.additionalAnnotations | object | `{}` | additional annotations for the deployment, if required |
| apiProxy.additionalLabels | object | `{}` |  |
| apiProxy.affinity | object | `{}` | affinity template ref: https://kubernetes.io/docs/concepts/configuration/assign-pod-node/#affinity-and-anti-affinity |
| apiProxy.enabled | bool | `false` | should the proxy be deployed? |
| apiProxy.image | object | `{"pullPolicy":"IfNotPresent","repository":"envoyproxy/envoy","tag":"v1.27-latest"}` | configuration to be used for the image of the proxy |
| apiProxy.image.pullPolicy | string | `"IfNotPresent"` | pull policy to be used |
| apiProxy.image.repository | string | `"envoyproxy/envoy"` | repository to get the proxy from |
| apiProxy.image.tag | string | `"v1.27-latest"` | tag to be used |
| apiProxy.nodeSelector | object | `{}` | selector template ref: https://kubernetes.io/docs/user-guide/node-selection/ |
| apiProxy.replicaCount | int | `1` | initial number of target replications, can be different if autoscaling is enabled |
| apiProxy.revisionHistoryLimit | int | `3` | number of old replicas to be retained |
| apiProxy.service | object | `{"annotations":{},"nameOverride":null,"port":8080,"type":"ClusterIP"}` | configuration for the proxy service |
| apiProxy.service.annotations | object | `{}` | addtional annotations, if required |
| apiProxy.service.nameOverride | string | `nil` | name to be used for the proxy service. |
| apiProxy.service.port | int | `8080` | port to be used by the service |
| apiProxy.service.type | string | `"ClusterIP"` | service type |
| apiProxy.sidecars | list | `[]` | additional sidecars for the deployment, if required |
| apiProxy.tolerations | list | `[]` | tolerations template ref: ref: https://kubernetes.io/docs/concepts/configuration/taint-and-toleration/ |
| apiProxy.updateStrategy.rollingUpdate | object | `{"maxSurge":1,"maxUnavailable":0}` | new pods will be added gradually |
| apiProxy.updateStrategy.rollingUpdate.maxSurge | int | `1` | number of pods that can be created above the desired amount while updating |
| apiProxy.updateStrategy.rollingUpdate.maxUnavailable | int | `0` | number of pods that can be unavailable while updating |
| apiProxy.updateStrategy.type | string | `"RollingUpdate"` | type of the update |
| apis | list | `[{"basePath":"/tmf-api/party/v4","image":"tmforum-party-catalog","name":"party-catalog"},{"basePath":"/tmf-api/customerBillManagement/v4","image":"tmforum-customer-bill-management","name":"customer-bill-management"},{"basePath":"/tmf-api/customerManagement/v4","image":"tmforum-customer-management","name":"customer-management"},{"basePath":"/tmf-api/productCatalogManagement/v4","image":"tmforum-product-catalog","name":"product-catalog"},{"basePath":"/tmf-api/productInventory/v4","image":"tmforum-product-inventory","name":"product-inventory"},{"basePath":"/tmf-api/productOrderingManagement/v4","image":"tmforum-product-ordering-management","name":"product-ordering-management"},{"basePath":"/tmf-api/resourceCatalog/v4","image":"tmforum-resource-catalog","name":"resource-catalog"},{"basePath":"/tmf-api/resourceFunctionActivation/v4","image":"tmforum-resource-function-activation","name":"resource-function-activation"},{"basePath":"/tmf-api/resourceInventoryManagement/v4","image":"tmforum-resource-inventory","name":"resource-inventory"},{"basePath":"/tmf-api/serviceCatalogManagement/v4","image":"tmforum-service-catalog","name":"service-catalog"},{"basePath":"/tmf-api/serviceInventory/v4","image":"tmforum-service-inventory","name":"service-inventory"},{"basePath":"/tmf-api/accountManagement/v4","image":"tmforum-account","name":"account-management"},{"basePath":"/tmf-api/agreementManagement/v4","image":"tmforum-agreement","name":"agreement-management"},{"basePath":"/tmf-api/partyRoleManagement/v4","image":"tmforum-party-role","name":"party-role"},{"basePath":"/tmf-api/usageManagement/v4","image":"tmforum-usage-management","name":"usage-management"},{"basePath":"/tmf-api/quote/v4","image":"tmforum-quote","name":"quote"},{"basePath":"/tmf-api/resourceOrderingManagement/v4","image":"tmforum-resource-order-management","name":"resource-order-management"},{"basePath":"/tmf-api/serviceOrdering/v4","image":"tmforum-service-order-management","name":"service-ordering-management"},{"basePath":"/tmf-api/softwareCompute/v4","image":"tmforum-software-management","name":"software-management"}]` | be aware: when you change the image repositrory or the tag for an api, you have to provide both values for the changes to take effect |
| autoscaling.enabled | bool | `false` | should autoscaling be enabled for the context broker |
| autoscaling.maxReplicas | int | `10` | maximum number of running pods |
| autoscaling.metrics | list | `[]` | metrics to react on |
| autoscaling.minReplicas | int | `1` | minimum number of running pods |
| defaultConfig.accessPolicy.audit.enabled | string | `nil` | log the policy decisions (app default `false`); `false` is rendered too |
| defaultConfig.accessPolicy.audit.listDetail | string | `nil` | `summary`, `denied` or `all` (app default `summary`) |
| defaultConfig.accessPolicy.defaultDecision | string | `nil` | decision when no policy applies, `allow` or `deny` (app default `allow`) |
| defaultConfig.accessPolicy.enabled | bool | `false` | enable the access-policy filter; nothing is rendered while false |
| defaultConfig.accessPolicy.jwt.audience | string | `""` | expected token audience |
| defaultConfig.accessPolicy.jwt.identityClaim | string | `nil` | claim identifying the caller (app default `verifiableCredential.issuer`) |
| defaultConfig.accessPolicy.jwt.issuer | string | `""` | expected token issuer |
| defaultConfig.accessPolicy.jwt.jwksUri | string | `""` | uri of the jwks to verify the token with |
| defaultConfig.accessPolicy.legacyBindings | string | `nil` | keep the legacy policy bindings (app default `true`); `false` is rendered too |
| defaultConfig.accessPolicy.mode | string | `nil` | `enforce` or `observe` (app default `enforce`) |
| defaultConfig.accessPolicy.pdp.path | string | `nil` | path of the decision endpoint (app default `/validate`) |
| defaultConfig.accessPolicy.pdp.timeout | string | `nil` | timeout for the pdp request (app default `2s`) |
| defaultConfig.accessPolicy.pdp.url | string | `""` | url of the policy decision point |
| defaultConfig.additionalAnnotations | object | `{}` | additional annotations for the deployment, if required |
| defaultConfig.additionalEnvVars | list | `[{"name":"API_EXTENSION_ENABLED","value":"true"}]` | a list of additional env vars to be set, check the tm-forum api docu for all available options |
| defaultConfig.additionalLabels | object | `{}` | additional labels for the deployment, if required |
| defaultConfig.affinity | object | `{}` | affinity template ref: https://kubernetes.io/docs/concepts/configuration/assign-pod-node/#affinity-and-anti-affinity |
| defaultConfig.cache | object | `{"entities":{"expireAfterAccess":"2s","expireAfterWrite":"2s","maximumSize":1000},"subscriptions":{"expireAfterAccess":"14d","expireAfterWrite":"14d","maximumSize":1000}}` | cache config for connecting the broker |
| defaultConfig.cache.entities | object | `{"expireAfterAccess":"2s","expireAfterWrite":"2s","maximumSize":1000}` | entities cache |
| defaultConfig.cache.entities.expireAfterAccess | string | `"2s"` | how fast should the cache entry expire after it was last accessed? |
| defaultConfig.cache.entities.expireAfterWrite | string | `"2s"` | how fast should the cache entry expire after it was written? |
| defaultConfig.cache.entities.maximumSize | int | `1000` | maximum size of the cache |
| defaultConfig.cache.subscriptions | object | `{"expireAfterAccess":"14d","expireAfterWrite":"14d","maximumSize":1000}` | subscriptions cache |
| defaultConfig.cache.subscriptions.expireAfterAccess | string | `"14d"` | how fast should the cache entry expire after it was last accessed? |
| defaultConfig.cache.subscriptions.expireAfterWrite | string | `"14d"` | how fast should the cache entry expire after it was written? |
| defaultConfig.cache.subscriptions.maximumSize | int | `1000` | maximum size of the cache |
| defaultConfig.contextUrl | string | `"https://smartdatamodels.org/context.jsonld"` | default context to be used when contacting the context broker |
| defaultConfig.countHeader | string | `nil` | Name of the response header the target NGSI-LD broker uses to report the total number of entities matching a query. Default NGSILD-Results-Count |
| defaultConfig.endpointsPort | int | `9090` | metrics and health port |
| defaultConfig.envFrom | list | `[]` | configMapRef/secretRef sources for the tmforum container, e.g. further ACCESS_POLICY_* keys from a ConfigMap owned by an umbrella chart. Explicit env entries win on name clashes, so chart-rendered settings override these |
| defaultConfig.environments | list | `[]` | Additional Micronaut environments, appended after the cache environment and storageBackend. Prefer storageBackend to name the backend; rendering fails if this names a different one |
| defaultConfig.image | object | `{"pullPolicy":"IfNotPresent","repository":"quay.io/fiware","tag":""}` | configuration to be used for the image of the container |
| defaultConfig.image.pullPolicy | string | `"IfNotPresent"` | pull policy to be used |
| defaultConfig.image.repository | string | `"quay.io/fiware"` | repository to get the container from |
| defaultConfig.image.tag | string | `""` | overrides the image tag whose default is the chart appVersion |
| defaultConfig.livenessProbe.failureThreshold | int | `3` |  |
| defaultConfig.livenessProbe.healthPath | string | `"/health/liveness"` | path to be used for the health check |
| defaultConfig.livenessProbe.initialDelaySeconds | int | `30` |  |
| defaultConfig.livenessProbe.periodSeconds | int | `10` |  |
| defaultConfig.livenessProbe.successThreshold | int | `1` |  |
| defaultConfig.livenessProbe.timeoutSeconds | int | `30` |  |
| defaultConfig.logLevel | string | `"INFO"` | log level of the api |
| defaultConfig.ngsiLd | object | `{"path":"ngsi-ld/v1","readTimeout":"30s","url":"http://context-broker:1026"}` | ngsi-ld broker connection information, ignored with storageBackend `postgresql` |
| defaultConfig.ngsiLd.path | string | `"ngsi-ld/v1"` | base path for the ngsi-ld api |
| defaultConfig.ngsiLd.readTimeout | string | `"30s"` | timeout for requests ot the broker |
| defaultConfig.ngsiLd.url | string | `"http://context-broker:1026"` | address of the broker |
| defaultConfig.nodeSelector | object | `{}` | selector template ref: https://kubernetes.io/docs/user-guide/node-selection/ |
| defaultConfig.port | int | `8080` | port to be used for the app |
| defaultConfig.postgresql.database | string | `nil` | database name (POSTGRES_DB) |
| defaultConfig.postgresql.existingSecret | string | `""` | existing Secret holding the password, and the user if userKey is set; no password is rendered without it |
| defaultConfig.postgresql.host | string | `nil` | database host (POSTGRES_HOST) |
| defaultConfig.postgresql.outboxLease | string | `nil` | how long one instance may take to deliver a batch of the notification outbox before another claims the same rows again, e.g. `20m` (TMFORUM_OUTBOX_LEASE, app default 10m). Raise it when an event reaches more than ~224 hubs, or when the timeouts of the `notifications` http client are raised |
| defaultConfig.postgresql.passwordKey | string | `"password"` | key in existingSecret holding the password (POSTGRES_PASSWORD) |
| defaultConfig.postgresql.pool.initialSize | string | `nil` | initial size of the connection pool (POSTGRES_POOL_INITIAL_SIZE) |
| defaultConfig.postgresql.pool.maxAcquireTime | string | `nil` | maximum time to acquire a connection, ISO-8601, e.g. `PT10S` (POSTGRES_POOL_MAX_ACQUIRE_TIME) |
| defaultConfig.postgresql.pool.maxCreateConnectionTime | string | `nil` | maximum time to create a connection, ISO-8601 (POSTGRES_POOL_MAX_CREATE_CONNECTION_TIME) |
| defaultConfig.postgresql.pool.maxSize | string | `nil` | maximum size of the connection pool (POSTGRES_POOL_MAX_SIZE) |
| defaultConfig.postgresql.port | string | `nil` | database port (POSTGRES_PORT) |
| defaultConfig.postgresql.statementTimeout | string | `nil` | statement timeout in milliseconds (POSTGRES_STATEMENT_TIMEOUT) |
| defaultConfig.postgresql.user | string | `nil` | database user (POSTGRES_USER), ignored when userKey is set |
| defaultConfig.postgresql.userKey | string | `""` | key in existingSecret holding the user (POSTGRES_USER); requires existingSecret |
| defaultConfig.priorityClassName | string | `""` | priority class to be assigned to the pods ref: https://kubernetes.io/docs/concepts/scheduling-eviction/pod-priority-preemption/ |
| defaultConfig.prometheus | object | `{"enabled":true,"path":"/prometheus"}` | configuration for proemtheus metrics |
| defaultConfig.prometheus.enabled | bool | `true` | should it be enabled; `false` also renders MICRONAUT_METRICS_ENABLED=false (do not also set that variable in additionalEnvVars) |
| defaultConfig.prometheus.path | string | `"/prometheus"` | path to get the metrics from |
| defaultConfig.readinessProbe.failureThreshold | int | `3` |  |
| defaultConfig.readinessProbe.initialDelaySeconds | int | `30` |  |
| defaultConfig.readinessProbe.periodSeconds | int | `10` |  |
| defaultConfig.readinessProbe.readinessPath | string | `"/health/readiness"` | path to be used for the health check |
| defaultConfig.readinessProbe.successThreshold | int | `1` |  |
| defaultConfig.readinessProbe.timeoutSeconds | int | `30` |  |
| defaultConfig.replaceOnUpdate | string | `nil` | When true, updateDomainEntity uses batchEntityUpsert replace (read-merge-write) instead of PATCH /attrs. Required for Scorpio 6.x which appends to array attributes on PATCH. Unset keeps the app/profile default; `false` is rendered too (needed on Scorpio < 6 with `application-scorpio.yaml`). Do not also set GENERAL_REPLACE_ON_UPDATE in additionalEnvVars |
| defaultConfig.replicaCount | int | `1` | initial number of target replications, can be different if autoscaling is enabled |
| defaultConfig.resources | object | `{}` | tmforum resource requests and limits, we leave the default empty to make that a concious choice by the user. for the autoscaling to make sense, you should configure this. |
| defaultConfig.revisionHistoryLimit | int | `3` | number of old replicas to be retained |
| defaultConfig.serverHost | string | `"http://tm-forum-api-svc:8080"` | host that the tm-forum api can be reached at |
| defaultConfig.sidecars | list | `[]` | additional sidecars for the deployment, if required |
| defaultConfig.storageBackend | string | `"scorpio"` | storage backend of tmforum-api 3.x: `scorpio` (default), `orion-ld` or `postgresql`, overridable per entry of `apis`. Naming it also activates the app's profile for that backend, e.g. the Scorpio query dialect, which on Scorpio < 6 needs `replaceOnUpdate: false`. Set it to `""` to name none, as chart versions before 0.21.0 did; 3.x then aborts at startup unless ngsiLd.url is `http://localhost:1026` |
| defaultConfig.tolerations | list | `[]` | tolerations template ref: ref: https://kubernetes.io/docs/concepts/configuration/taint-and-toleration/ |
| defaultConfig.topologySpreadConstraints | list | `[]` | topology spread constraints template ref: https://kubernetes.io/docs/concepts/scheduling-eviction/topology-spread-constraints/ |
| defaultConfig.updateStrategy.rollingUpdate | object | `{"maxSurge":1,"maxUnavailable":0}` | new pods will be added gradually |
| defaultConfig.updateStrategy.rollingUpdate.maxSurge | int | `1` | number of pods that can be created above the desired amount while updating |
| defaultConfig.updateStrategy.rollingUpdate.maxUnavailable | int | `0` | number of pods that can be unavailable while updating |
| defaultConfig.updateStrategy.type | string | `"RollingUpdate"` | type of the update |
| fullnameOverride | string | `""` | option to override the fullname config in the _helpers.tpl |
| health.broker.allowedResponseCodes | list | `[200]` | broker health endpoint response codes to be acceptable as 'healthy' |
| health.broker.enabled | bool | `false` | enable including the broker state in the service's health state |
| health.broker.path | string | `"/q/health"` | path to be used for broker health endpoint |
| health.broker.urlOverride | string | `""` | to be set if the broker url differs from defaultConfig.ngsiLd.url |
| ingress.annotations | object | `{}` | annotations to be added to the ingress |
| ingress.className | string | `nil` | class of the ingress controller to handle the ingress |
| ingress.enabled | bool | `false` | should there be an ingress to connect tmforum with the public internet |
| ingress.hosts | list | `[{"host":"localhost"}]` | all hosts to be provided |
| ingress.hosts[0] | object | `{"host":"localhost"}` | provide a hosts and the paths that should be available |
| ingress.tls | list | `[]` | configure the ingress' tls |
| nameOverride | string | `""` | option to override the name config in the _helpers.tpl |
| redis.architecture | string | `"standalone"` |  |
| redis.auth.enabled | bool | `false` |  |
| redis.auth.sentinel | bool | `false` |  |
| redis.cacheConfig.uri | string | `"redis://tmforum-redis-master:6379"` | uri of redis master |
| redis.enabled | bool | `false` | enable redis caching? |
| redis.fullnameOverride | string | `"tmforum-redis"` |  |
| redis.global.security.allowInsecureImages | bool | `true` |  |
| redis.image.repository | string | `"bitnamilegacy/redis"` |  |
| redis.master.containerSecurityContext.enabled | bool | `false` |  |
| redis.master.podSecurityContext.enabled | bool | `false` |  |
| route.annotations | object | `{}` | annotations to be added to the route |
| route.enabled | bool | `false` |  |
| route.host | string | `"localhost"` | host to be used |
| route.tls | object | `{}` | tls configuration for the route |
| service.annotations | object | `{}` | addtional annotations, if required |
| service.port | int | `8080` | port to be used by the service |
| service.type | string | `"ClusterIP"` | service type |
| serviceAccount | object | `{"create":false}` | if a tmforum specific service account should be used, it can be configured here ref: https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/ |
| serviceAccount.create | bool | `false` | specifies if the account should be created |
| ui.additionalEnvVars | list | `[]` | a list of additional env vars to be set, f.e. TMF_TIMEOUT_MS or TMF_INSECURE |
| ui.affinity | object | `{}` | affinity template, only used when the ui runs as a deployment of its own |
| ui.enabled | bool | `false` | should the ui be deployed? |
| ui.endpoint | string | `""` | tmforum endpoint the ui reads from, the only one its proxy will reach. Defaults to the all-in-one on localhost, or to the apiProxy service |
| ui.image | object | `{"pullPolicy":"IfNotPresent","repository":"quay.io/fiware/tmforum-ui","tag":""}` | configuration to be used for the image of the ui |
| ui.image.pullPolicy | string | `"IfNotPresent"` | pull policy to be used |
| ui.image.repository | string | `"quay.io/fiware/tmforum-ui"` | repository to get the container from |
| ui.image.tag | string | `""` | overrides the image tag whose default is the chart appVersion |
| ui.nodeSelector | object | `{}` | selector template, only used when the ui runs as a deployment of its own |
| ui.port | int | `3000` | port the ui listens on. As a sidecar it shares the pod's network with the all-in-one, so it must differ from defaultConfig.port and defaultConfig.endpointsPort |
| ui.replicaCount | int | `1` | number of replicas, only used when the ui runs as a deployment of its own |
| ui.resources | object | `{}` | ui resource requests and limits |
| ui.service.annotations | object | `{}` | addtional annotations, if required |
| ui.service.port | int | `8080` | port to be used by the service |
| ui.service.type | string | `"ClusterIP"` | service type |
| ui.tolerations | list | `[]` | tolerations template, only used when the ui runs as a deployment of its own |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)