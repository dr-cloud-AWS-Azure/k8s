{{/* 모든 리소스에 붙는 공통 라벨 */}}
{{- define "petclinic.labels" -}}
app.kubernetes.io/part-of: petclinic
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{/* 앱(web · was)별 selector. 한 번 배포한 뒤에는 바꾸지 않는다 (Deployment selector 는 수정 불가) */}}
{{- define "petclinic.selector" -}}
tier: {{ . }}
{{- end -}}
