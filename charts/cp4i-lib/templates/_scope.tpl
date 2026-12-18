{{/*
=============================================================================
Operator scope (every Subscription belongs to the cp4i-operators chart)
  global.operators.scope = namespace : operators in the CP4I namespace, with
                                       its own OperatorGroup.
  global.operators.scope = cluster   : operators in openshift-operators
                                       (global-operators OperatorGroup).
=============================================================================
*/}}

{{- define "cp4i-lib.scope" -}}
{{- $s := ((.Values.global).operators).scope | default "namespace" -}}
{{- if not (has $s (list "namespace" "cluster")) -}}
{{- fail (printf "global.operators.scope must be 'namespace' or 'cluster' (got '%s')." $s) -}}
{{- end -}}
{{- $s -}}
{{- end -}}

{{/*
Namespace where the chart creates its resources (instances, gate): the
release namespace (helm -n), the CP4I namespace.
*/}}
{{- define "cp4i-lib.namespace" -}}
{{- .Release.Namespace -}}
{{- end -}}

{{/*
Namespace where the operators (Subscriptions, CSVs) live.
*/}}
{{- define "cp4i-lib.operatorNamespace" -}}
{{- if eq (include "cp4i-lib.scope" .) "cluster" -}}
{{- ((.Values.global).operators).clusterNamespace | default "openshift-operators" -}}
{{- else -}}
{{- include "cp4i-lib.namespace" . -}}
{{- end -}}
{{- end -}}

{{/*
Namespace holding the CatalogSources.
*/}}
{{- define "cp4i-lib.catalogNamespace" -}}
{{- (.Values.global).catalogNamespace | default "openshift-marketplace" -}}
{{- end -}}

{{/*
Namespaces in which to look for an operator CSV. The release namespace always
comes first (in cluster scope OLM copies the CSV there, unless
OLMConfig.spec.features.disableCopiedCSVs is set), then the operator namespace.
*/}}
{{- define "cp4i-lib.csvNamespaces" -}}
{{- list (include "cp4i-lib.namespace" .) (include "cp4i-lib.operatorNamespace" .) | uniq | join " " -}}
{{- end -}}
