{{/*
Effective settings of one queue manager (defaults + entry), as YAML.
Usage: {{ $qm := include "mq.qm" (dict "root" . "qm" .) | fromYaml }}
*/}}
{{- define "mq.qm" -}}
{{- $qm := mergeOverwrite (deepCopy .root.Values.queueManagerDefaults) (deepCopy .qm) -}}
{{- if not $qm.name -}}{{- fail "queueManagers[].name is required." -}}{{- end -}}
{{- if not $qm.qmName -}}{{- $_ := set $qm "qmName" ($qm.name | upper | replace "-" "_") -}}{{- end -}}
{{- if and (eq $qm.availability "NativeHA") (ne $qm.storage.type "persistent-claim") -}}
{{- fail (printf "queue manager %s: NativeHA requires storage.type=persistent-claim." $qm.name) -}}
{{- end -}}
{{- toYaml $qm -}}
{{- end -}}

{{- define "mq.configMapName" -}}
{{- printf "%s-%s" .qm .suffix | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* "true" when a queue manager uses TLS or client certificates are requested. */}}
{{- define "mq.tlsUsed" -}}
{{- $used := not (empty .Values.pki.clientCertificates) -}}
{{- range $entry := .Values.queueManagers -}}
{{- $qm := include "mq.qm" (dict "root" $ "qm" $entry) | fromYaml -}}
{{- if $qm.tls.enabled -}}{{- $used = true -}}{{- end -}}
{{- end -}}
{{- if $used -}}true{{- end -}}
{{- end -}}

{{/* "true" when a TLS queue manager trusts the clients CA. */}}
{{- define "mq.trustClients" -}}
{{- range $entry := .Values.queueManagers -}}
{{- $qm := include "mq.qm" (dict "root" $ "qm" $entry) | fromYaml -}}
{{- if and $qm.tls.enabled $qm.tls.trustClientsCA -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{/*
"true" when the certificates are rendered: with the instances, and only if
cert-manager is there.
*/}}
{{- define "mq.renderPki" -}}
{{- if and (include "mq.tlsUsed" .) (include "cp4i-lib.renderInstances" (dict "root" . "api" "mq.ibm.com/v1beta1/QueueManager")) -}}
{{- if not (include "cp4i-lib.renderInstances" (dict "root" . "api" "cert-manager.io/v1/Certificate")) -}}
{{- fail "TLS is enabled but cert-manager is not installed: install cp4i-cluster with certManager.enabled=true first." -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/* Router domain: pki.appsDomain, else the cluster Ingress config. */}}
{{- define "mq.appsDomain" -}}
{{- if .Values.pki.appsDomain -}}
{{- .Values.pki.appsDomain -}}
{{- else -}}
{{- dig "spec" "domain" "" (lookup "config.openshift.io/v1" "Ingress" "" "cluster" | default dict) -}}
{{- end -}}
{{- end -}}

{{- define "mq.serverSecret" -}}{{ printf "%s-server-tls" .name | trunc 63 | trimSuffix "-" }}{{- end -}}
{{- define "mq.clientsTrustSecret" -}}{{ printf "%s-clients-ca-trust-tls" .Release.Name | trunc 63 | trimSuffix "-" }}{{- end -}}


{{/*
ConfigMap holding the OpenShift service CA, for the queue managers that send
traces. Not openshift-service-ca.crt: the MQ operator names the volume after
the ConfigMap, and a volume name cannot contain dots.
*/}}
{{- define "mq.serviceCAConfigMap" -}}
{{- printf "%s-service-ca" .Release.Name -}}
{{- end -}}

{{/* "true" if at least one queue manager sends traces. */}}
{{- define "mq.monitoringUsed" -}}
{{- range .Values.queueManagers -}}
{{- if (include "mq.qm" (dict "root" $ "qm" .) | fromYaml).monitoring.enabled }}true{{ end -}}
{{- end -}}
{{- end -}}
