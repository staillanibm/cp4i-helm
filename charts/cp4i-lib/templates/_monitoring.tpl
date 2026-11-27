{{/*
=============================================================================
OTLP gRPC endpoint of an Integration Monitoring instance (monitoring chart),
for the components that send traces: the explicit value, or the "grpcs"
endpoint of the Monitoring status, in the chart namespace.
Args: root, instance (Monitoring name), endpoint (explicit, may be empty),
      owner (name used in the error message).
=============================================================================
*/}}
{{- define "cp4i-lib.monitoringEndpoint" -}}
{{- if .endpoint -}}
{{- .endpoint -}}
{{- else -}}
{{- $ns := include "cp4i-lib.namespace" .root -}}
{{- $mon := lookup "integration.ibm.com/v1beta1" "Monitoring" $ns .instance -}}
{{- $uri := "" -}}
{{- range (dig "status" "endpoints" list (default dict $mon)) -}}
{{- if eq .name "grpcs" }}{{ $uri = .uri }}{{ end -}}
{{- end -}}
{{- if not $uri -}}
{{- fail (printf "%s: monitoring is enabled but Monitoring %s/%s has no grpcs endpoint yet (not deployed or not Ready, or rendering offline / in Argo CD). Wait for it, or set monitoring.endpoint." .owner $ns .instance) -}}
{{- end -}}
{{- $uri -}}
{{- end -}}
{{- end -}}
