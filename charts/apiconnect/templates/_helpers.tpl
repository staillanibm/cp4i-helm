{{/* Apps domain of the cluster: the value, else the cluster Ingress config. */}}
{{- define "apiconnect.domain" -}}
{{- $d := .Values.domain -}}
{{- if not $d -}}
{{- $d = dig "spec" "domain" "" (default dict (lookup "config.openshift.io/v1" "Ingress" "" "cluster")) -}}
{{- end -}}
{{- $d | required "domain: no cluster Ingress config (rendering offline / in Argo CD?). Set domain (apps domain of the cluster)." -}}
{{- end -}}

{{/* Endpoint host. Args: root, name. */}}
{{- define "apiconnect.host" -}}
{{- printf "%s-%s.%s" .name (include "cp4i-lib.namespace" .root) (include "apiconnect.domain" .root) -}}
{{- end -}}

{{/* hosts: [{name: <host>}] of an endpoint. Args: root, name. */}}
{{- define "apiconnect.endpoint" -}}
{{- toYaml (dict "hosts" (list (dict "name" (include "apiconnect.host" .)))) -}}
{{- end -}}

{{/*
version, license and imagePullSecrets of a subsystem CR, from the alm-example
of its kind. Args: root, kind, example.
*/}}
{{- define "apiconnect.common" -}}
{{- $args := dict "root" .root "key" "apiconnect" "kind" .kind "example" .example -}}
{{- $l := dict "accept" true "use" .root.Values.use "license" (include "cp4i-lib.operandLicense" (merge (dict "value" .root.Values.license) $args)) -}}
{{- $out := dict "version" (include "cp4i-lib.operandVersion" (merge (dict "value" .root.Values.version) $args)) "license" $l -}}
{{- with .root.Values.imagePullSecrets }}{{ $_ := set $out "imagePullSecrets" . }}{{ end -}}
{{- toYaml $out -}}
{{- end -}}

{{/* metadata of a subsystem CR. Args: root, name, wave. */}}
{{- define "apiconnect.metadata" -}}
name: {{ .name }}
namespace: {{ include "cp4i-lib.namespace" .root }}
labels:
  {{- include "cp4i-lib.labels" .root | nindent 2 }}
annotations:
  argocd.argoproj.io/sync-wave: {{ .wave | default "3" | quote }}
{{- end -}}

{{/* Generated password Secret, reused on upgrades. Args: root, name, data (dict key -> fixed value; "" = generated). */}}
{{- define "apiconnect.generatedSecret" -}}
{{- $ns := include "cp4i-lib.namespace" .root -}}
{{- $existing := (lookup "v1" "Secret" $ns .name).data | default dict -}}
{{- $data := dict -}}
{{- range $k, $v := .data -}}
{{- $_ := set $data $k (or $v (index $existing $k | default "" | b64dec) (randAlphaNum 20)) -}}
{{- end }}
apiVersion: v1
kind: Secret
metadata:
  name: {{ .name }}
  namespace: {{ $ns }}
  labels:
    {{- include "cp4i-lib.labels" .root | nindent 4 }}
  annotations:
    argocd.argoproj.io/sync-wave: "2"
    # Never deleted by helm uninstall: the subsystems keep their data with it.
    helm.sh/resource-policy: keep
type: Opaque
data:
  {{- range $k, $v := $data }}
  {{ $k }}: {{ $v | b64enc }}
  {{- end }}
{{- end -}}

{{/* Host of the mail server. */}}
{{- define "apiconnect.mailHost" -}}
{{- $m := .Values.postConfig.mailServer -}}
{{- if $m.builtin -}}
{{- printf "%s-mailpit.%s.svc" .Release.Name (include "cp4i-lib.namespace" .) -}}
{{- else -}}
{{- $m.host | required "postConfig.mailServer.host is required when builtin is false." -}}
{{- end -}}
{{- end -}}

{{/*
Issuer of the endpoint certificates, created by the API Connect operator
(also used for the Nano Gateway application certificate): the ClusterIssuer
apic-ingress-cluster-issuer when the operator is cluster-wide, the Issuer
apic-ingress-issuer when it is in the namespace.
*/}}
{{- define "apiconnect.ingressIssuer" -}}
{{- if eq (include "cp4i-lib.scope" .) "cluster" -}}
{name: apic-ingress-cluster-issuer, kind: ClusterIssuer}
{{- else -}}
{name: apic-ingress-issuer, kind: Issuer}
{{- end -}}
{{- end -}}
