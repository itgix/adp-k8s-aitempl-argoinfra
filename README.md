# Description

This is a template repository for the ITGix ADP (Application development platform) for ArgoCD gitops repo that is tailored towards AI workloads. 

- Sample RAG apps

- Vector databases

- Batch and scheduling systems that run on Kubernetes that allow complex bat


# AI profile services

Toggled from `helm/infra-services/values.yaml` (or, per environment, from the customer's
environment YAML which the installer forwards into `infra-facts.yaml`):

| Service | Chart | Toggle flag(s) |
|---|---|---|
| qdrant-vectordb | `helm/qdrant-vectordb` | `qdrant_vectordb` |
| rag-demo | `helm/rag-demo` | `ragdemo_enabled` |
| adp-devops-agent | `helm/adp-devops-agent` | `adp_devops_agent_enabled` |
| kubernetes-mcp-server | `helm/kubernetes-mcp-server` | `kubernetes_mcp_server_enabled`, `kubernetes_mcp_server_write_enabled` |

See each chart's own README for what it does and how to configure it.

## adp-devops-agent Bedrock model settings

The agent calls Bedrock through the Converse API. The `awsSettings` map in `helm/adp-devops-agent/values.yaml` holds the settings (`BEDROCK_MODEL_ID`, `BEDROCK_REGION`, `BEDROCK_EFFORT`, `BEDROCK_MAX_TOKENS`, `BEDROCK_TEMPERATURE`, `BEDROCK_READ_TIMEOUT_SECONDS`); empty optional values are not rendered.

The default model is Claude Opus 5.5 (`eu.anthropic.claude-opus-5-5`), the EU geo inference profile, which keeps requests inside EU regions. It only works when the Bedrock call region (`BEDROCK_REGION`, default `AWS_REGION`) is an EU region; for an environment outside the EU use `us.anthropic.claude-opus-5-5` (US regions) or `global.anthropic.claude-opus-5-5` (any region, no data residency). Override `awsSettings.BEDROCK_MODEL_ID` per environment in `helm/adp-devops-agent/values/<env>/<region>/values.yaml`. Alternatives:

- `global.anthropic.claude-opus-5-5`: Claude Opus 5.5, any region, no data residency.
- `global.anthropic.claude-sonnet-5-5`: Claude Sonnet 5.5, cheaper.
- `eu.anthropic.claude-opus-4-6-v1`: Claude Opus 4.6, EU profile, the previous default.
- `global.anthropic.claude-fable-5-1`: Claude Fable 5.1, an explicit per-environment choice; requires the data-retention mode below.

Fable models require the AWS account's Bedrock data-retention mode `aws_review` in the region the agent calls (`BEDROCK_REGION`, default `AWS_REGION`). With `aws_review`, prompts and completions of models that require it (Fable 5/5.1) are retained inside AWS for up to 30 days and may be reviewed by AWS; they are not shared with Anthropic. Models that allow zero retention are unaffected. Without it the call fails with `ValidationException: ... data retention mode 'default' is not available for this model`. The installer does not change this setting. See the [AWS documentation](https://docs.aws.amazon.com/bedrock/latest/userguide/data-retention.html) and board issue #365.

```bash
eval "$(aws configure export-credentials --profile <profile> --format env)"
# check (expect "mode": "aws_review" or "provider_data_share")
curl -s --aws-sigv4 "aws:amz:<region>:bedrock" --user "$AWS_ACCESS_KEY_ID:$AWS_SECRET_ACCESS_KEY" \
  -H "x-amz-security-token: $AWS_SESSION_TOKEN" https://bedrock.<region>.amazonaws.com/data-retention
# opt in (account-wide in that region; needs bedrock:PutAccountDataRetention)
curl -s -X PUT --aws-sigv4 "aws:amz:<region>:bedrock" --user "$AWS_ACCESS_KEY_ID:$AWS_SECRET_ACCESS_KEY" \
  -H "x-amz-security-token: $AWS_SESSION_TOKEN" -H "Content-Type: application/json" \
  -d '{"mode":"aws_review"}' https://bedrock.<region>.amazonaws.com/data-retention
```


# ArgoCD Installation
1. Install ArgoCD via HELM:

```
 cd helm/argo-cd
 helm upgrade --install argocd .  -n argocd -f values.yaml --create-namespace
```
2. Output initial Admin password. It is auto-generated and we need it to access the UI or via argo-cli

```
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d)
```

3. Register the initial GitLab repository using Kubernetes Manifest

```
cd manifests/argocd
kubectl apply -f gitlab-repo.yaml -n argocd
```

This will register the repository in ArgoCD. The username and password ( in this case GitLab Access token) need to be provided in the manifest. They are then stored in Kubernetes Secret.

4. Create initial Application that is actually ArgoCD itself

```
kubectl apply -f argocd-application.yaml
```
4.1. Deploy the `my-app` application that is used to monitor a specific path/source for changes and auto-create applicaitons or other resources from there.

This will create an Application that is actually ArgoCD, which we initially installed. The repository and values are configured in the manifest and can be further edited.

5. Auto addition of applications.
Creating CRD of kind Application inside `manifests/applications` will automatically be picked up by argocd and created.
To enable this we need to deploy the app of apps:
This is for applications that will be the same across all stages and regions
```
kubectl apply -f app-of-app.yaml
```

Then install application services for the specific stage and region:
```
kubectl apply -n argocd -f ./manifests/applications/infra-app-stages/stage/eu-west-1/infra-services.yaml
```

P.S. 

There is also a generic application.yaml that has all options for creating other applications. Can be used for reference.


# Kyverno policy engine (optional)

Three optional `infra-services` Applications are shipped, all disabled by default. Set the keys in the environment YAML (they reach `infra-facts.yaml`):

| Key | Default | Effect |
|---|---|---|
| `enable_kyverno` | `false` | Deploys Kyverno (`helm/kyverno`, chart 3.5.2) into the `kyverno` namespace. |
| `enable_default_policies` | `false` | Deploys the best-practices policies (`helm/kyverno-policies`, chart 0.2.0), `validationFailureAction: Audit`. Requires `enable_kyverno`. |
| `enable_policy_reporter` | `false` | Deploys Policy Reporter with its UI (`helm/policy-reporter`, chart 2.24.1) behind an ALB ingress. |
| `policy_reporter_ingress_annotations` | `{}` | Extra ingress annotations for Policy Reporter, merged last over the built-in ALB annotations; see [Ingress and service account overrides](#ingress-and-service-account-overrides). |
| `policy_reporter_ingress_host` | `policies-<project>-<environment>-<region>.<dns_main_domain>` | Optional host override for the Policy Reporter ingress. |
| `kyverno_branch`, `default_policies_branch`, `policy_reporter_branch` | `HEAD` | Optional git revision of the destination GitOps repo each Application tracks. |

Per-environment overrides go in `helm/<kyverno|kyverno-policies|policy-reporter>/values/<environment>/<region>/values.yaml`.

# Ingress and service account overrides

Backstage, Grafana and Policy Reporter ingresses, and the external-dns and external-secrets service
accounts, accept overrides from the environment YAML (through `infra-facts.yaml`). The key names are
the same as in the standard template. This template is AWS only, so `aws_` is the only cloud prefix.
Later keys win, and maps are merged over the built-in annotations:

| Setting | Keys, broadest to most specific |
|---|---|
| Ingress class (default `alb`) | `ingress_class_name`, `aws_ingress_class_name`, `<app>_ingress_class_name` |
| Ingress annotations | `ingress_annotations`, `aws_ingress_annotations`, `<app>_ingress_annotations` |
| Service account annotations | `service_account_annotations`, `aws_service_account_annotations`, `external_dns_service_account_annotations` or `external_secrets_service_account_annotations` |

`<app>` is `backstage`, `grafana` or `policy_reporter`. Further keys:

| Key | Default | Effect |
|---|---|---|
| `grafana_ingress_host` | `<project>-<region>-grafana-<environment>.<dns_main_domain>` | Grafana host, used for the ingress rule and the external-dns record. |
| `grafana_ingress_group_name` | `public` | ALB ingress group of Grafana. |
| `grafana_ingress_scheme` | `internet-facing` | ALB scheme of Grafana. |
| `grafana_load_balancer_attributes` | not set | `alb.ingress.kubernetes.io/load-balancer-attributes` of the Grafana ingress. |
| `enable_backstage_public_alb` | not set | `true` puts Backstage in the `public` ALB ingress group. |

```yaml
grafana_ingress_host: grafana.example.com
aws_ingress_annotations:
  alb.ingress.kubernetes.io/ssl-policy: ELBSecurityPolicy-TLS13-1-2-2021-06
```

The Qdrant and RAG demo ingresses do not read these keys.

**Upgrade notes.**

- **The Grafana URL changes** from `grafana.<dns_main_domain>` to
  `<project>-<region>-grafana-<environment>.<dns_main_domain>`. Set
  `grafana_ingress_host: grafana.<dns_main_domain>` to keep the old one. Before, the ingress rule and
  the external-dns annotation named different hosts.
- **Prometheus and Alertmanager are no longer exposed.** Their ingresses, and the
  `prometheus.<dns_main_domain>` and `alertmanager.<dns_main_domain>` hosts, are gone. Use a
  port-forward:

  ```bash
  kubectl -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090:9090
  kubectl -n monitoring port-forward svc/kube-prometheus-stack-alertmanager 9093:9093
  ```

- **The external-dns domain filter now takes effect.** It read `main_domain`, which is not an AWS
  environment config key, so the filter was empty and external-dns managed every hosted zone it could
  reach. It now uses `dns_main_domain`: records for hosts outside that domain are neither created,
  updated nor removed any more. Check for such hosts before upgrading.

# adp-devops-agent validation settings

The `helm/adp-devops-agent` chart renders these maps into the agent ConfigMap (UPPER_SNAKE keys, string values). Override them in `helm/adp-devops-agent/values/<environment>/<region>/values.yaml`.

The comma-separated `ENABLED_VALIDATORS` form needs agent v1.2.2 or later; v1.2.1 and earlier fail at startup parsing it. The `helm` and `kyverno` checks need agent v1.3.0, whose image ships helm, kubeconform with the Kubernetes schemas, and the Kyverno CLI.

```yaml
validationSettings:
  ENABLED_VALIDATORS: "yamllint,helm,k8s-schema,kyverno"   # comma-separated validator names
  MAX_CORRECTION_ROUNDS: "2"                  # read by the agent once the correction loop ships
```

## Concurrent generation

The chart pins the agent image to v1.3.1. From v1.3.1 the agent answers `/health` during generate runs, so the liveness probe no longer restarts it mid-run, and generate requests run in parallel, each on its own working copy. Index refreshes are serialised among themselves and never block generates.

```yaml
generationSettings:
  MAX_CONCURRENT_GENERATIONS: "3"   # generate runs executed at once; a request over the cap waits for a slot
```

`MAX_CONCURRENT_GENERATIONS` defaults to `3` and needs agent v1.3.1 or later; older images ignore the variable.

The `infra-services` Application also sets `infraContext` from infra-facts. Empty values are omitted from the ConfigMap:

| Env name | Source |
|---|---|
| `INFRA_GITOPS_REPO_URL` | `gitops_destination_repo` |
| `INFRA_GITOPS_REVISION` | `default_policies_branch`, default `HEAD` |

The `kyverno` check reads the infra GitOps repo at `INFRA_GITOPS_REVISION` with the agent's GitLab token and checks a proposal per affected environment/region against the `helm/kyverno-policies` chart as the `default-policies` Application renders it. It only runs where that environment's `infra-services` values set `enable_kyverno` and `enable_default_policies` (see [Kyverno policy engine](#kyverno-policy-engine-optional)); elsewhere, or when the agent's token cannot read the infra repo, the check is reported as skipped with the reason.

There is no environment or region setting: the agent takes the target environment and region from the request and the application's `values/<env>/<region>/` folders.

The agent's GitOps repository (`GITOPS_REPO_URL`) and GitLab URL (`GITLAB_URL`, the `<scheme>://<host>` of that repository) come from `applications_destination_repo` in infra-facts, set by the `infra-services` Application. When the key is unset neither variable is rendered, and the agent (v1.2.1 and later) refuses to start because `GITOPS_REPO_URL` is required.

# Backstage git integration

The Backstage Application derives the git host, owner and repo from
`applications_destination_repo` in infra-facts. Any `http://` or `https://` URL with at least
`<owner>/<repo>` in its path works, including self-hosted GitLab hosts and nested groups
(`https://git.example.com/group/subgroup/apps.git` gives the owner `group/subgroup`). Nothing is
derived from other URL forms such as SSH. Credentials embedded in the URL (`user:password@`) are
dropped.

| Container variable | Value | Used for |
|---|---|---|
| `GIT_APP_HOST`, `GIT_APP_OWNER`, `GIT_APP_REPO` | derived host, owner and repo; not set when nothing is derived | `environment.secrets.repoHost`, `repoOwner` and `repoName` in scaffolder templates |
| `GITLAB_INTEGRATION_HOST` | the derived host; not set when that host is `github.com`, `bitbucket.org` or `dev.azure.com`, or when nothing is derived | `integrations.gitlab` in `helm/backstage/values.yaml`, which defaults to `gitlab.com` |

The GitLab integration always uses `https://` and authenticates with `GITLAB_TOKEN`. The GitHub
integration is fixed to `github.com`. The `${VAR:-default}` form that `helm/backstage/values.yaml`
uses for the GitLab host needs a Backstage image built with `@backstage/config-loader` 1.8.0 or
newer; every `itgix-adp-backstage` tag from v1.2.2 on qualifies.

`github.com`, `bitbucket.org` and `dev.azure.com` are never treated as GitLab. Any other host is, so
an environment on another non-GitLab host (GitHub Enterprise, Bitbucket Server) must override the
integrations list as shown below; otherwise `GITLAB_TOKEN` is configured for that host.

**Upgrade note.** The GitLab integration host now follows `applications_destination_repo`; it used
to be fixed to one host. An environment whose applications destination repo is on `github.com`,
`bitbucket.org` or `dev.azure.com` now gets the `gitlab.com` default from
`helm/backstage/values.yaml`. If Backstage has to reach a different GitLab host, override the list in
the environment's values file in the destination repo:

```yaml
# helm/backstage/values/<env>/<region>/values.yaml
backstage:
  backstage:
    appConfig:
      integrations:
        gitlab:                    # replaces the default list
          - host: git.example.com
            baseUrl: https://git.example.com
            apiBaseUrl: https://git.example.com/api/v4
            token: ${GITLAB_TOKEN}
```

An environment whose own values file overrides `repoOwner` / `repoName` under
`scaffolder.defaultEnvironment.secrets` must add `repoHost` there as well.

The Application now also sets `CLOUD_REGION` from `region` in infra-facts. The scaffolder reads it as
`environment.secrets.region`; it was not set before.

# Dependency updates (Renovate)

A self-hosted Renovate run (scheduled pipeline) opens pull requests against this template
repository for Helm chart and container image updates. The repository-specific rules live in
`.github/renovate.json5`; the schedule, PR limit, dependency dashboard and labels come from the
runner's global configuration. Renovate PRs are never auto-merged: each one is reviewed, merged
and released with a tag like any other change. The installer does not copy `.github/` into
customer GitOps repositories, so Renovate only ever runs against this template.

Tracked:

- Chart dependencies in every `helm/*/Chart.yaml`, one PR per chart directory named after the
  chart. Major updates get the extra label `major`.
- Image tags in the values files we write ourselves: `helm/adp-devops-agent/values.yaml` (private
  ECR) and `helm/fluent-bit/values.yaml`. An adp-devops-agent PR reminds the reviewer to sync the
  `prompts` copy in that values file with the new tag.
- Image strings that the values parser cannot see, through regex managers:
  `adpagent.image` in `helm/adp-agent/values.yaml` (private ECR), both `image.version` keys
  (`readonly` and `write`) in `helm/kubernetes-mcp-server/values.yaml`, updated together with the
  chart dependency in one PR, and `image` and `ragdemoCXimage` in `helm/rag-demo/values.yaml`,
  whose build-number tags (`31`, `ver19`) are compared as integers.

Deliberately not tracked:

- `helm/argo-cd/`, a vendored copy of the upstream chart that is upgraded by hand (issue #283),
  and every `charts/` subdirectory.
- The other values files. Most are full copies of upstream defaults (kube-prometheus-stack, loki,
  tempo, qdrant-vectordb, ...), whose image tags follow the chart version; the rest are short
  overrides without image pins.
- `latest` tags, and the sample manifests under `manifests/`.

To track a new image: if it sits in a hand-written values file under the usual
`image.repository`/`image.tag` keys, add that file to the `helm-values` allow-list rule in
`.github/renovate.json5`. If it is a single `image: <name>:<tag>` string or lives in a template,
add a `customManagers` entry with a `managerFilePatterns` entry for the file and a `matchStrings`
regex that captures `depName` and `currentValue` (JavaScript regex syntax, no lookbehind). Never
point Renovate at a full upstream copy of a values file or manifest.
