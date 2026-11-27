{{/*
=============================================================================
Operand version / license, read from the alm-examples of the installed
operator CSV, unless
an explicit value is given.

`lookup` returns nothing with `helm template`, `--dry-run=client` and in
Argo CD: set the explicit value in those cases, the helper fails with a clear
message otherwise.
=============================================================================
*/}}

{{/*
alm-example spec as JSON ("{}" if not found).
Args: root, key (versions matrix key), kind, example (optional alm-example name).
*/}}
{{- define "cp4i-lib.almSpec" -}}
{{- $root := .root -}}
{{- $v := include "cp4i-lib.versionEntry" (list $root .key) | fromYaml -}}
{{- $prefix := printf "%s." ($v.csvPrefix | default $v.package) -}}
{{- $kind := .kind -}}
{{- $example := .example | default "" -}}
{{- $spec := dict -}}
{{- $found := false -}}
{{- range $ns := splitList " " (include "cp4i-lib.csvNamespaces" $root) -}}
{{- if not $found -}}
{{- $csvs := lookup "operators.coreos.com/v1alpha1" "ClusterServiceVersion" $ns "" -}}
{{- range (default (dict) $csvs).items -}}
{{- if and (not $found) (hasPrefix $prefix .metadata.name) (eq (default "" (.status).phase) "Succeeded") -}}
{{- $examples := (index (default (dict) .metadata.annotations) "alm-examples") | default "[]" | fromJsonArray -}}
{{- range $examples -}}
{{- if and (not $found) (eq .kind $kind) (or (eq $example "") (eq .metadata.name $example)) -}}
{{- $spec = .spec -}}
{{- $found = true -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $spec | toJson -}}
{{- end -}}

{{/*
Args: root, key, kind, example, value (explicit override, may be empty).
*/}}
{{- define "cp4i-lib.operandVersion" -}}
{{- if .value -}}
{{- .value -}}
{{- else -}}
{{- $v := (include "cp4i-lib.almSpec" . | fromJson).version -}}
{{- if not $v -}}
{{- fail (printf "No %s version given and no %s alm-example found in a Succeeded CSV (operator not installed yet, or rendering offline / in Argo CD). Set the version explicitly." .kind .kind) -}}
{{- end -}}
{{- $v -}}
{{- end -}}
{{- end -}}

{{- define "cp4i-lib.operandLicense" -}}
{{- if .value -}}
{{- .value -}}
{{- else -}}
{{- $l := dig "license" "license" "" (include "cp4i-lib.almSpec" . | fromJson) -}}
{{- if not $l -}}
{{- fail (printf "No %s license ID given and no %s alm-example found in a Succeeded CSV (operator not installed yet, or rendering offline / in Argo CD). Set the license ID explicitly." .kind .kind) -}}
{{- end -}}
{{- $l -}}
{{- end -}}
{{- end -}}

{{/*
An image of the installed operator (CSV spec.relatedImages), unless an
explicit value is given: the last relatedImage whose name starts with prefix.
Args: root, key (versions matrix key), prefix, value (explicit image), owner.
*/}}
{{- define "cp4i-lib.relatedImage" -}}
{{- if .value -}}
{{- .value -}}
{{- else -}}
{{- $root := .root -}}
{{- $v := include "cp4i-lib.versionEntry" (list $root .key) | fromYaml -}}
{{- $csvPrefix := printf "%s." ($v.csvPrefix | default $v.package) -}}
{{- $prefix := .prefix -}}
{{- $image := "" -}}
{{- range $ns := splitList " " (include "cp4i-lib.csvNamespaces" $root) -}}
{{- if not $image -}}
{{- range (default (dict) (lookup "operators.coreos.com/v1alpha1" "ClusterServiceVersion" $ns "")).items -}}
{{- if and (hasPrefix $csvPrefix .metadata.name) (eq (default "" (.status).phase) "Succeeded") -}}
{{- range (.spec.relatedImages | default list) -}}
{{- if hasPrefix $prefix (.name | default "") -}}{{- $image = .image -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if not $image -}}
{{- fail (printf "%s: no %s* image in the relatedImages of a Succeeded %s CSV (operator not installed yet, or rendering offline / in Argo CD). Set the image explicitly." .owner $prefix $csvPrefix) -}}
{{- end -}}
{{- $image -}}
{{- end -}}
{{- end -}}
