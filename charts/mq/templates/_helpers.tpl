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
