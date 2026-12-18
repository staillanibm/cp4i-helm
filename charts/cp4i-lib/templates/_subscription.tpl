{{/*
=============================================================================
OLM Subscription for one product of the versions matrix.
An empty channel is omitted, so OLM uses the package default channel.
config (optional): Subscription spec.config (resources, env, nodeSelector,
tolerations…) that OLM applies to the operator Deployment.
Usage: {{ include "cp4i-lib.subscription" (dict "root" . "key" "mq" "syncWave" "1") }}
=============================================================================
*/}}
{{- define "cp4i-lib.subscription" -}}
{{- $root := .root -}}
{{- $v := include "cp4i-lib.versionEntry" (list $root .key) | fromYaml -}}
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: {{ $v.package }}
  namespace: {{ include "cp4i-lib.operatorNamespace" $root }}
  labels:
    {{- include "cp4i-lib.labels" $root | nindent 4 }}
  annotations:
    argocd.argoproj.io/sync-wave: {{ .syncWave | default "1" | quote }}
spec:
  name: {{ $v.package }}
  source: {{ $v.catalog.name }}
  sourceNamespace: {{ include "cp4i-lib.catalogNamespace" $root }}
  {{- with $v.channel }}
  channel: {{ . }}
  {{- end }}
  installPlanApproval: {{ (($root.Values.global).operators).installPlanApproval | default "Automatic" }}
  {{- with .config }}
  config:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end -}}
