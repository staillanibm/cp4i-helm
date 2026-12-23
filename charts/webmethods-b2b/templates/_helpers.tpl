{{/*
Spec of the B2BInstance: the alm-example, then license, version, storage
class and extraSpec.
*/}}
{{- define "webmethods-b2b.spec" -}}
{{- $root := . -}}
{{- $i := .Values.instance -}}
{{- $args := dict "root" $root "key" "webmethodsB2b" "kind" "B2BInstance" "example" $i.almExample -}}
{{- /* Offline with an explicit version, the alm-example (sizing) is skipped
when the versions matrix has no webmethodsB2b entry (sc2.yaml). */ -}}
{{- $spec := dict -}}
{{- if hasKey (($root.Values.global).versions | default dict) "webmethodsB2b" -}}
{{- $spec = include "cp4i-lib.almSpec" $args | fromJson -}}
{{- end -}}
{{- $_ := set $spec "license" (dict
      "accept" true
      "license" (required "license.license is required (the operator gives no default)" $root.Values.license.license)
      "use" $root.Values.license.use
      "metric" $root.Values.license.metric) -}}
{{- $_ = set $spec "version" (include "cp4i-lib.operandVersion" (merge (dict "value" $i.version) $args)) -}}
{{- /* database.managed.storage.storageClassName: every PVC of the database. */ -}}
{{- $db := $spec.database | default (dict "type" "managed") -}}
{{- $managed := $db.managed | default dict -}}
{{- $storage := $managed.storage | default dict -}}
{{- $_ = set $storage "storageClassName" (include "cp4i-lib.storageClass" (dict "root" $root "kind" "block" "value" ($i.storageClass | default $storage.storageClassName))) -}}
{{- $_ = set $managed "storage" $storage -}}
{{- $_ = set $db "managed" $managed -}}
{{- $_ = set $spec "database" $db -}}
{{- $spec = mergeOverwrite $spec (deepCopy ($i.extraSpec | default dict)) -}}
{{- toYaml $spec -}}
{{- end -}}
