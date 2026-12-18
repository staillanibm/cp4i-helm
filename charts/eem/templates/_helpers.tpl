{{/* An entry of gateways merged over gatewayDefaults, as YAML. */}}
{{- define "eem.gateway" -}}
{{- $gw := mergeOverwrite (deepCopy .root.Values.gatewayDefaults) (deepCopy .gateway) -}}
{{- if not $gw.name -}}{{- fail "gateways[].name is required." -}}{{- end -}}
{{- /* Lists are replaced, not merged: an entry's listeners replace the defaults. */ -}}
{{- with .gateway.listeners }}{{ $_ := set $gw "listeners" . }}{{ end -}}
{{- $_ := set $gw "gatewayID" ($gw.gatewayID | default $gw.name) -}}
{{- toYaml $gw -}}
{{- end -}}

{{/* "true" if at least one gateway sends traces to Integration Monitoring. */}}
{{- define "eem.monitoringUsed" -}}
{{- range .Values.gateways -}}
{{- if (include "eem.gateway" (dict "root" $ "gateway" .) | fromYaml).monitoring.enabled }}true{{ end -}}
{{- end -}}
{{- end -}}

{{/* License of an instance. Args: root, kind, example, value. */}}
{{- define "eem.license" -}}
{{- $l := include "cp4i-lib.operandLicense" (dict "root" .root "key" "eem" "kind" .kind "example" .example "value" .value) -}}
{{- toYaml (dict "accept" true "license" $l "metric" "VIRTUAL_PROCESSOR_CORE" "use" .root.Values.use) -}}
{{- end -}}
