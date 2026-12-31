{/* vim: set filetype=mustache: */}}


{{/*
Create metadata.name variable
*/}}
{{- define "metadata.name" -}}
{{- $name := default .appName -}}
{{- printf "%s" $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}


{{/*
Create chart.name as version used by the chart label
*/}}
{{- define "metadata.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}


{{/*
Create metadata.labels
*/}}
{{- define "metadata.labels" -}}
helm.sh/chart: {{ include "metadata.chart" . }}
app.kubernetes.io/name: {{ include "metadata.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}


{{/*
Create metadata.selectorLabels
*/}}
{{- define "metadata.selectorLabels" -}}
{{ $parts := split "-" .appName }}
{{- if eq $parts._1 "svc" }}
app.kubernetes.io/name: {{ printf "%s" $parts._0 }}
{{- else if eq $parts._2 "svc" }}
app.kubernetes.io/name: {{ printf "%s-%s" $parts._0 $parts._1}}
{{- else }}
app.kubernetes.io/name: {{ include "metadata.name" . }}
{{- end }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}


{{/*
Resolve the ingress class, alb by default. Overrides from broadest to most
specific: ingress_class_name, aws_ingress_class_name, <app>_ingress_class_name.
*/}}
{{- define "infra-services.ingressClassName" -}}
{{- $infraServices := .infraServices -}}
{{- $className := default "alb" (index $infraServices "ingress_class_name") -}}
{{- $className = default $className (index $infraServices "aws_ingress_class_name") -}}
{{- default $className (index $infraServices (printf "%s_ingress_class_name" .app)) -}}
{{- end -}}


{{/*
Build the ALB ingress annotations. User-supplied maps are merged in this order:
ingress_annotations, aws_ingress_annotations, <app>_ingress_annotations.
*/}}
{{- define "infra-services.ingressAnnotations" -}}
{{- $infraServices := .infraServices -}}
{{- $app := .app -}}
{{- $annotations := dict
      "external-dns.alpha.kubernetes.io/hostname" .host
      "alb.ingress.kubernetes.io/listen-ports" "[{\"HTTP\": 80}, {\"HTTPS\": 443}]"
      "alb.ingress.kubernetes.io/scheme" "internet-facing"
      "alb.ingress.kubernetes.io/target-type" "ip"
-}}
{{- if ne $app "policy_reporter" -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/ssl-redirect" "443" -}}
{{- end -}}
{{- if index $infraServices (printf "enable_%s_public_alb" $app) -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/group.name" "public" -}}
{{- end -}}
{{- if eq $app "backstage" -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/target-group-attributes" "stickiness.enabled=true,stickiness.lb_cookie.duration_seconds=86400" -}}
{{- else if eq $app "keycloak" -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/healthcheck-path" "/realms/master" -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/success-codes" "200" -}}
{{- else if has $app (list "grafana" "policy_reporter") -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/group.name" "public" -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/healthcheck-path" "/" -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/success-codes" "200-404" -}}
{{- end -}}
{{- if eq $app "grafana" -}}
{{- $_ := set $annotations "kubernetes.io/ingress.class" (include "infra-services.ingressClassName" .) -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/actions.response-503" "{\"type\":\"fixed-response\",\"fixedResponseConfig\":{\"contentType\":\"text/plain\",\"statusCode\":\"503\",\"messageBody\":\"503 Service Unavailable\"}}" -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/group.name" (default "public" (index $infraServices "grafana_ingress_group_name")) -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/scheme" (default "internet-facing" (index $infraServices "grafana_ingress_scheme")) -}}
{{- with index $infraServices "grafana_load_balancer_attributes" -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/load-balancer-attributes" . -}}
{{- end -}}
{{- end -}}
{{- mergeOverwrite
      $annotations
      (default dict (index $infraServices "ingress_annotations"))
      (default dict (index $infraServices "aws_ingress_annotations"))
      (default dict (index $infraServices (printf "%s_ingress_annotations" $app)))
    | toYaml -}}
{{- end -}}


{{/*
Keycloak host and OIDC issuer. Must match idp-installer build_argocd_values.
*/}}
{{- define "infra-services.keycloakHost" -}}
{{- printf "%s-%s-keycloak-%s.%s" (index .infraServices "project_name") (index .infraServices "region") (index .infraServices "environment") (index .infraServices "dns_main_domain") -}}
{{- end -}}
{{- define "infra-services.keycloakIssuer" -}}
{{- printf "https://%s/realms/%s" (include "infra-services.keycloakHost" .) (default "adp" (index .infraServices "keycloak_realm")) -}}
{{- end -}}


{{/*
Merge service-account annotations from broadest to most specific:
service_account_annotations, aws_service_account_annotations,
<app>_service_account_annotations.
*/}}
{{- define "infra-services.serviceAccountAnnotations" -}}
{{- $infraServices := .infraServices -}}
{{- mergeOverwrite
      (deepCopy .defaultAnnotations)
      (default dict (index $infraServices "service_account_annotations"))
      (default dict (index $infraServices "aws_service_account_annotations"))
      (default dict (index $infraServices (printf "%s_service_account_annotations" .app)))
    | toYaml -}}
{{- end -}}
