{{/*
Keys of global.versions (one CatalogSource each), as a JSON array.
*/}}
{{- define "cp4i-operators.catalogKeys" -}}
{{- keys ((.Values.global).versions | default dict) | sortAlpha | toJson -}}
{{- end -}}

{{/*
"true" when this release installs cert-manager: enabled, and no Subscription
created outside of this release already exists (lookup is empty offline and
with Argo CD, where the chart then always renders it).
*/}}
{{- define "cp4i-operators.certManagerManaged" -}}
{{- $cm := .Values.certManager -}}
{{- if $cm.enabled -}}
{{- $sub := lookup "operators.coreos.com/v1alpha1" "Subscription" $cm.operatorNamespace $cm.package -}}
{{- if or (not $sub) (eq (dig "metadata" "annotations" "meta.helm.sh/release-name" "" $sub) .Release.Name) -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{/* Namespace of the Nano Gateway operator, fixed by the API Connect docs. */}}
{{- define "cp4i-operators.nanoNamespace" -}}datapower-nano-system{{- end -}}

{{/*
CRDs of an operator from its release file (files/<operator>/crds.yaml), with
the chart labels. Kept on helm uninstall: deleting a CRD deletes every
resource of its kind. Args: root, file.
*/}}
{{- define "cp4i-operators.crds" -}}
{{- $root := .root -}}
{{- range $doc := splitList "\n---" ($root.Files.Get .file) -}}
{{- if contains "kind: CustomResourceDefinition" $doc -}}
{{- $crd := fromYaml $doc -}}
{{- $_ := set $crd.metadata "labels" (include "cp4i-lib.labels" $root | fromYaml) -}}
{{- $_ := set $crd.metadata "annotations" (merge (dict "argocd.argoproj.io/sync-wave" "0" "helm.sh/resource-policy" "keep") ($crd.metadata.annotations | default dict)) }}
---
{{ toYaml $crd }}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
ClusterRole of an operator from its release file
(files/<operator>/clusterrole.yaml), with the chart labels. Args: root, file.
*/}}
{{- define "cp4i-operators.clusterRole" -}}
{{- $role := .root.Files.Get .file | fromYaml -}}
{{- $_ := set $role.metadata "labels" (include "cp4i-lib.labels" .root | fromYaml) -}}
{{- $_ := set $role.metadata "annotations" (dict "argocd.argoproj.io/sync-wave" "1") }}
---
{{ toYaml $role }}
{{- end -}}
