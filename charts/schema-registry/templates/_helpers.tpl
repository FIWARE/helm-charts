{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart — delegates to `fiwareCommon.names.name`.
*/}}
{{- define "schemaRegistry.name" -}}
{{- include "fiwareCommon.names.name" . -}}
{{- end -}}

{{/*
Fully qualified app name — delegates to `fiwareCommon.names.fullname`.
*/}}
{{- define "schemaRegistry.fullname" -}}
{{- include "fiwareCommon.names.fullname" . -}}
{{- end -}}

{{/*
Chart name and version as used by the chart label — delegates to `fiwareCommon.names.chart`.
*/}}
{{- define "schemaRegistry.chart" -}}
{{- include "fiwareCommon.names.chart" . -}}
{{- end -}}

{{/*
Name of the service account to use — delegates to `fiwareCommon.serviceAccount.name`.
*/}}
{{- define "schemaRegistry.serviceAccountName" -}}
{{- include "fiwareCommon.serviceAccount.name" . -}}
{{- end -}}

{{/*
Common labels — delegates to `fiwareCommon.labels.standard`.
*/}}
{{- define "schemaRegistry.labels" -}}
{{- include "fiwareCommon.labels.standard" . -}}
{{- end -}}

{{/*
Name of the database Secret. `database.existingSecret` only counts when its `enabled` flag is
true; otherwise falls back to `<fullname>`.
*/}}
{{- define "schemaRegistry.secretName" -}}
{{- $existing := "" -}}
{{- if .Values.database.existingSecret.enabled -}}
{{-   $existing = .Values.database.existingSecret -}}
{{- end -}}
{{- include "fiwareCommon.secrets.name"
      (dict "context" . "existingSecret" $existing) -}}
{{- end -}}

{{/*
Key of the database password within the Secret. Same `enabled` gate as `schemaRegistry.secretName`.
*/}}
{{- define "schemaRegistry.passwordKey" -}}
{{- $existing := "" -}}
{{- if .Values.database.existingSecret.enabled -}}
{{-   $existing = .Values.database.existingSecret -}}
{{- end -}}
{{- include "fiwareCommon.secrets.key"
      (dict "context" . "existingSecret" $existing "defaultKey" "password") -}}
{{- end -}}

{{/*
Name of the management Service (`<fullname>-management`). Hand-rolled because
`fiwareCommon.service.tpl` ignores `nameOverride` in common 0.1.2.
*/}}
{{- define "schemaRegistry.managementServiceName" -}}
{{- include "fiwareCommon.names.fullname" (dict "context" . "component" "management") -}}
{{- end -}}

{{/*
JDBC url of the external PostgreSQL database.
*/}}
{{- define "schemaRegistry.jdbcUrl" -}}
{{- printf "jdbc:postgresql://%s:%v/%s" .Values.database.host .Values.database.port .Values.database.name -}}
{{- end -}}
