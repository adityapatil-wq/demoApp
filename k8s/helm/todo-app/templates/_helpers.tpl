{{/*
Object names of the subcharts, computed with the SAME library function the
subcharts use, by handing todo-lib.fullname a small context that looks like
the subchart's (its values + its chart name + this release).
*/}}
{{- define "todo-app.subchartFullname" -}}
{{- $ctx := dict "Values" (index .root.Values .alias) "Chart" (dict "Name" .chart) "Release" .root.Release -}}
{{- include "todo-lib.fullname" $ctx -}}
{{- end }}

{{- define "todo-app.apiName" -}}
{{- include "todo-app.subchartFullname" (dict "root" . "alias" "api" "chart" "microservice") -}}
{{- end }}

{{- define "todo-app.webName" -}}
{{- include "todo-app.subchartFullname" (dict "root" . "alias" "web" "chart" "microservice") -}}
{{- end }}

{{- define "todo-app.mongoName" -}}
{{- include "todo-app.subchartFullname" (dict "root" . "alias" "mongodb" "chart" "mongodb") -}}
{{- end }}
