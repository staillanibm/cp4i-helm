{{/*
=============================================================================
cp4i-lib – common helpers
=============================================================================
*/}}

{{/*
Common labels applied to every resource.
*/}}
{{- define "cp4i-lib.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: cp4i
{{- end -}}

{{/*
"true" when the instances (CRs) of a chart must be rendered.
A release holds both the operator Subscription and the CRs, but Helm rejects a
kind whose CRD does not exist yet. So with global.instances=auto (default) the
CRs are rendered only once the cluster serves their API: the first
`helm upgrade --install` installs the operator, the next one adds the CRs
(Argo CD converges on its own, it renders with the cluster's API versions).
global.instances=always renders them unconditionally (offline rendering, or
Argo CD with SkipDryRunOnMissingResource).
Usage: {{- if include "cp4i-lib.renderInstances" (dict "root" . "api" "mq.ibm.com/v1beta1/QueueManager") }}
*/}}
{{- define "cp4i-lib.renderInstances" -}}
{{- $mode := (.root.Values.global).instances | default "auto" -}}
{{- if not (has $mode (list "auto" "always")) -}}
{{- fail (printf "global.instances must be 'auto' or 'always' (got '%s')." $mode) -}}
{{- end -}}
{{- if or (eq $mode "always") (.root.Capabilities.APIVersions.Has .api) -}}true{{- end -}}
{{- end -}}

{{/*
Fail unless the IBM license has been accepted explicitly.
*/}}
{{- define "cp4i-lib.requireLicenseAccept" -}}
{{- if not ((.Values.global).license).accept -}}
{{- fail "global.license.accept must be set to true to accept the IBM license (values/global.yaml)." -}}
{{- end -}}
{{- end -}}

{{/*
Version entry of a product from the versions matrix (versions/cd.yaml | sc2.yaml),
returned as YAML. Usage:
  {{- $v := include "cp4i-lib.versionEntry" (list . "mq") | fromYaml }}
*/}}
{{- define "cp4i-lib.versionEntry" -}}
{{- $root := index . 0 -}}
{{- $key := index . 1 -}}
{{- $entry := index (($root.Values.global).versions | default dict) $key -}}
{{- if not $entry -}}
{{- fail (printf "global.versions.%s is missing: pass a versions file (-f versions/cd.yaml or versions/sc2.yaml)." $key) -}}
{{- end -}}
{{- if not $entry.package -}}
{{- fail (printf "global.versions.%s.package is empty." $key) -}}
{{- end -}}
{{- toYaml $entry -}}
{{- end -}}
