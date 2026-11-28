{{- define "linkops.fullname" -}}
{{- .Release.Name | trunc 50 | trimSuffix "-" -}}
{{- end -}}

{{- define "linkops.labels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
app.kubernetes.io/part-of: linkops
app.kubernetes.io/version: {{ .Values.image.tag | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "linkops.selectorLabels" -}}
app.kubernetes.io/name: {{ .component }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
{{- end -}}

{{- define "linkops.image" -}}
{{ .ctx.Values.image.registry }}/linkops-{{ .component }}:{{ .ctx.Values.image.tag }}
{{- end -}}

{{- define "linkops.dbCluster" -}}
{{ include "linkops.fullname" . }}-db
{{- end -}}

{{- define "linkops.redisHost" -}}
{{ include "linkops.fullname" . }}-redis
{{- end -}}

{{/* Hardened container security context shared by all workloads */}}
{{- define "linkops.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
runAsNonRoot: true
capabilities:
  drop: [ALL]
{{- end -}}

{{- define "linkops.podSecurityContext" -}}
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{/* Env vars needed by both api and worker */}}
{{- define "linkops.commonEnv" -}}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ include "linkops.dbCluster" . }}-app
      key: uri
- name: REDIS_URL
  value: redis://{{ include "linkops.redisHost" . }}:6379/0
{{- end -}}
