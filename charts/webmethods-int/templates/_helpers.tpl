{{/*
Spec of a webMethods instance: the alm-example, then license, version,
tracing and extraSpec. Args: root, kind, example, version, license, extraSpec.
*/}}
{{- define "webmethods-int.spec" -}}
{{- $root := .root -}}
{{- $args := dict "root" $root "key" "webmethodsIntegration" "kind" .kind "example" .example -}}
{{- /* Offline with explicit version and license, the alm-example (sizing) is
skipped when the versions matrix has no webmethodsIntegration entry (sc2.yaml). */ -}}
{{- $spec := dict -}}
{{- if hasKey (($root.Values.global).versions | default dict) "webmethodsIntegration" -}}
{{- $spec = include "cp4i-lib.almSpec" $args | fromJson -}}
{{- end -}}
{{- $_ := set $spec "license" (dict
      "accept" true
      "license" (include "cp4i-lib.operandLicense" (merge (dict "value" .license) $args))
      "use" $root.Values.license.use
      "metric" $root.Values.license.metric) -}}
{{- $_ = set $spec "version" (include "cp4i-lib.operandVersion" (merge (dict "value" .version) $args)) -}}
{{- if $root.Values.monitoring.enabled -}}
{{- $_ = set $spec "telemetry" (dict "tracing" (dict "integrationMonitoring" (dict "enabled" true))) -}}
{{- end -}}
{{- $spec = mergeOverwrite $spec (deepCopy (.extraSpec | default dict)) -}}
{{- toYaml $spec -}}
{{- end -}}
