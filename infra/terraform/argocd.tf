# ---------------------------------------------------------------------------
# GitOps: Argo CD + a single bootstrap "root" Application (app-of-apps).
# Everything under gitops/apps in the repo is then owned by Argo CD —
# Terraform never touches application workloads.
# ---------------------------------------------------------------------------

resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.chart_versions.argocd
  namespace        = "argocd"
  create_namespace = true
  wait             = true
  timeout          = 600

  values = [file("${path.module}/values/argocd.yaml")]

  depends_on = [helm_release.traefik]
}

resource "helm_release" "argocd_root_app" {
  name       = "argocd-root"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.chart_versions.argocd_apps
  namespace  = helm_release.argocd.namespace

  values = [yamlencode({
    applications = {
      root = {
        namespace  = "argocd"
        project    = "default"
        finalizers = ["resources-finalizer.argocd.argoproj.io"]
        source = {
          repoURL        = var.gitops_repo_url
          targetRevision = var.gitops_revision
          path           = "gitops/apps"
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = "argocd"
        }
        syncPolicy = {
          automated = { prune = true, selfHeal = true }
        }
      }
    }
  })]

  # app workloads need the CRDs / operators these provide
  depends_on = [
    helm_release.cloudnative_pg,
    helm_release.kube_prometheus_stack,
    kubernetes_namespace_v1.app,
  ]
}
