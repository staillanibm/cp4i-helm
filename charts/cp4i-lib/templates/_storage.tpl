{{/*
=============================================================================
StorageClass of a persistent volume.
Args: root, kind ("block" | "file"), value (explicit class, may be empty).
  1. the explicit value,
  2. global.storage.<kind>Class (values/global.yaml),
  3. block only: the cluster default StorageClass (lookup).
Fails otherwise (file storage must be RWX: there is no safe default).
=============================================================================
*/}}
{{- define "cp4i-lib.storageClass" -}}
{{- $class := .value | default (index ((.root.Values.global).storage | default dict) (printf "%sClass" .kind)) | default "" -}}
{{- if and (not $class) (eq .kind "block") -}}
{{- range (lookup "storage.k8s.io/v1" "StorageClass" "" "").items -}}
{{- if and (not $class) (eq (index (default dict .metadata.annotations) "storageclass.kubernetes.io/is-default-class") "true") -}}
{{- $class = .metadata.name -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if not $class -}}
{{- if eq .kind "block" -}}
{{- fail "No block StorageClass: set global.storage.blockClass (values/global.yaml) – the cluster has no default StorageClass, or rendering offline / in Argo CD." -}}
{{- else -}}
{{- fail "No file (RWX) StorageClass: set global.storage.fileClass in values/global.yaml (e.g. a CephFS or NFS class)." -}}
{{- end -}}
{{- end -}}
{{- $class -}}
{{- end -}}
