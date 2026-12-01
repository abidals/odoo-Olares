{{/*
Odoo database master password. Generated once and reused on later renders so the
installed Secret keeps the same value across upgrades.
*/}}
{{- define "odoo.masterPassword" -}}
{{- $secretName := printf "%s-config" .Release.Name -}}
{{- $existing := lookup "v1" "Secret" .Release.Namespace $secretName -}}
{{- if and $existing $existing.data (index $existing.data "MASTER_PASSWORD") -}}
{{- index $existing.data "MASTER_PASSWORD" | b64dec -}}
{{- else -}}
{{- randAlphaNum 32 -}}
{{- end -}}
{{- end -}}
