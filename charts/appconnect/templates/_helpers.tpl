{{/*
spec.license of an App Connect instance.
Args: root, kind, example (alm-example), value (explicit license ID), use.
*/}}
{{- define "appconnect.license" -}}
{{- $args := dict "root" .root "key" "appconnect" "kind" .kind "example" .example -}}
{{- dict "accept" true "use" (.use | default .root.Values.use) "license" (include "cp4i-lib.operandLicense" (merge (dict "value" .value) $args)) | toYaml -}}
{{- end -}}

{{/*
spec.version of an App Connect instance. Args: as appconnect.license.
*/}}
{{- define "appconnect.version" -}}
{{- include "cp4i-lib.operandVersion" (merge (dict "value" .value) (dict "root" .root "key" "appconnect" "kind" .kind "example" .example)) -}}
{{- end -}}

{{/*
An IntegrationRuntime entry merged over integrationRuntimeDefaults, as YAML.
*/}}
{{- define "appconnect.ir" -}}
{{- $ir := mergeOverwrite (deepCopy .root.Values.integrationRuntimeDefaults) (deepCopy .ir) -}}
{{- if not $ir.name -}}{{- fail "integrationRuntimes[].name is required." -}}{{- end -}}
{{- toYaml $ir -}}
{{- end -}}

{{/* "true" if at least one IntegrationRuntime sends traces. */}}
{{- define "appconnect.monitoringUsed" -}}
{{- range .Values.integrationRuntimes -}}
{{- if (include "appconnect.ir" (dict "root" $ "ir" .) | fromYaml).monitoring.enabled }}true{{ end -}}
{{- end -}}
{{- end -}}

{{/* "true" if at least one IntegrationRuntime is an MQ client over TLS. */}}
{{- define "appconnect.mqClientUsed" -}}
{{- range .Values.integrationRuntimes -}}
{{- if ((include "appconnect.ir" (dict "root" $ "ir" .) | fromYaml).mqClient).enabled }}true{{ end -}}
{{- end -}}
{{- end -}}

{{/* Name of the generated server.conf.yaml override of a runtime (arg: runtime name). */}}
{{- define "appconnect.serverConf" -}}
{{- printf "%s-server-conf" . | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
server.conf.yaml override of a runtime, as YAML ("" when nothing to override).
Args: root, ir (merged entry).
*/}}
{{- define "appconnect.serverConfData" -}}
{{- $root := .root -}}
{{- $ir := .ir -}}
{{- $conf := dict -}}
{{- if ($ir.monitoring).enabled -}}
{{- $m := $ir.monitoring -}}
{{- $endpoint := include "cp4i-lib.monitoringEndpoint" (dict "root" $root "instance" $m.instance "endpoint" $m.endpoint "owner" (printf "integration runtime %s" $ir.name)) -}}
{{- /* The OpenShift service CA signs the Monitoring endpoint: it is mounted
in every pod with the service account token. */ -}}
{{- $_ := set $conf "ResourceManagers" (dict "OpenTelemetryManager" (dict
      "openTelemetryEnabled" true
      "exporterOtlpGrpcEndpoint" $endpoint
      "openTelemetryTruststoreType" "PEM"
      "openTelemetryTruststoreFile" "/var/run/secrets/kubernetes.io/serviceaccount/service-ca.crt"
      "openTelemetryGrpcSecurityId" $m.securityId)) -}}
{{- end -}}
{{- if ($ir.mqClient).enabled -}}
{{- $_ := set $conf "BrokerRegistry" (dict "mqKeyRepository" (printf "/home/aceuser/keystores/%s" $root.Values.mqClientKeystore.name)) -}}
{{- end -}}
{{- with $conf }}{{ printf "serverConfVersion: 1\n%s" (toYaml .) }}{{ end -}}
{{- end -}}

{{/* Labels of the instances: the chart labels plus the backup component label. */}}
{{- define "appconnect.labels" -}}
{{ include "cp4i-lib.labels" .root }}
backup.appconnect.ibm.com/component: {{ .component }}
{{- end -}}

{{/* Annotations of the BAR server resources (see bar-server.yaml). */}}
{{- define "appconnect.barServerAnnotations" -}}
helm.sh/hook: pre-install,pre-upgrade
helm.sh/hook-weight: "-10"
helm.sh/hook-delete-policy: before-hook-creation
argocd.argoproj.io/sync-wave: "2"
{{- end -}}

{{/* barURLs of the runtimes served by the BAR server of the chart, space separated. */}}
{{- define "appconnect.barServerURLs" -}}
{{- $prefix := printf "http://%s-bars." .Release.Name -}}
{{- $urls := list -}}
{{- if .Values.barServer.enabled -}}
{{- range .Values.integrationRuntimes -}}
{{- range (include "appconnect.ir" (dict "root" $ "ir" .) | fromYaml).barURL -}}
{{- if hasPrefix $prefix . }}{{ $urls = append $urls . }}{{ end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $urls | uniq | join " " -}}
{{- end -}}
