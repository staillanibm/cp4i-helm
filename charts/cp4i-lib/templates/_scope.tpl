{{/*
=============================================================================
Operator scope
  global.operators.scope = namespace : one OperatorGroup per CP4I namespace
                                       (cp4i-platform), each product chart owns
                                       its own Subscription.
  global.operators.scope = cluster   : operators live in openshift-operators
                                       (global-operators OperatorGroup), all
                                       Subscriptions are owned by cp4i-cluster.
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
Namespace where the chart creates its resources (instances, gate):
  namespace (chart values) > global.namespace (values/global.yaml) > helm -n
*/}}
{{- define "cp4i-lib.namespace" -}}
{{- .Values.namespace | default (.Values.global).namespace | default .Release.Namespace -}}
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
"true" when the given layer owns the Subscriptions for the current scope:
  scope=cluster   -> layer "cluster" (cp4i-cluster chart)
  scope=namespace -> layer "product" (cp4i-platform and product charts)
Usage: {{- if include "cp4i-lib.ownsSubscription" (dict "root" . "layer" "product") }}
*/}}
{{- define "cp4i-lib.ownsSubscription" -}}
{{- $scope := include "cp4i-lib.scope" .root -}}
{{- if or (and (eq $scope "cluster") (eq .layer "cluster")) (and (eq $scope "namespace") (eq .layer "product")) -}}true{{- end -}}
{{- end -}}

{{/*
Namespaces in which to look for an operator CSV. The release namespace always
comes first (in cluster scope OLM copies the CSV there, unless
OLMConfig.spec.features.disableCopiedCSVs is set), then the operator namespace.
*/}}
{{- define "cp4i-lib.csvNamespaces" -}}
{{- list (include "cp4i-lib.namespace" .) (include "cp4i-lib.operatorNamespace" .) | uniq | join " " -}}
{{- end -}}
