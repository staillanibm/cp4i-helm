{{/*
Keys of global.versions that get a CatalogSource, as a JSON array.
*/}}
{{- define "cp4i-cluster.catalogKeys" -}}
{{- $all := keys ((.Values.global).versions | default dict) | sortAlpha -}}
{{- $inc := .Values.catalogs.include | default list -}}
{{- $out := list -}}
{{- range $k := $all -}}
{{- if and (or (empty $inc) (has $k $inc)) (not (has $k ($.Values.catalogs.exclude | default list))) -}}
{{- $out = append $out $k -}}
{{- end -}}
{{- end -}}
{{- range $k := $inc -}}
{{- if not (has $k $all) -}}
{{- fail (printf "catalogs.include: '%s' is not a key of global.versions." $k) -}}
{{- end -}}
{{- end -}}
{{- if eq (include "cp4i-lib.scope" $) "cluster" -}}
{{- range $k := $.Values.clusterOperators.subscribe -}}
{{- if not (has $k $out) -}}
{{- fail (printf "clusterOperators.subscribe: '%s' has no CatalogSource (check catalogs.include/exclude)." $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $out | toJson -}}
{{- end -}}

{{/*
"true" when this release installs cert-manager: enabled, and no Subscription
created outside of this release already exists (lookup is empty offline and
with Argo CD, where the chart then always renders it).
*/}}
{{- define "cp4i-cluster.certManagerManaged" -}}
{{- $cm := .Values.certManager -}}
{{- if $cm.enabled -}}
{{- $sub := lookup "operators.coreos.com/v1alpha1" "Subscription" $cm.operatorNamespace $cm.package -}}
{{- if or (not $sub) (eq (dig "metadata" "annotations" "meta.helm.sh/release-name" "" $sub) .Release.Name) -}}true{{- end -}}
{{- end -}}
{{- end -}}
