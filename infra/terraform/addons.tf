# ---------------------------------------------------------------------------
# Platform add-ons installed into the cluster.
# Application workloads are NOT managed here — Argo CD delivers them (argocd.tf).
# ---------------------------------------------------------------------------

resource "helm_release" "traefik" {
  name             = "traefik"
  repository       = "https://traefik.github.io/charts"
  chart            = "traefik"
  version          = var.chart_versions.traefik
  namespace        = "traefik"
  create_namespace = true
  wait             = true

  values = [yamlencode({
    service = { spec = { type = "NodePort" } }
    ports = {
      web       = { nodePort = 30080 }
      websecure = { expose = { default = false } }
    }
    ingressClass = { enabled = true, isDefaultClass = true }
    # NodePort has no LB address; publish one so Ingress status is populated
    # (Argo CD reports Ingresses without an address as Progressing forever).
    providers = {
      kubernetesIngress = {
        publishedService = { enabled = false }
        ingressEndpoint  = { ip = "127.0.0.1" }
      }
    }
    # pin the controller to the node that has the host port mapping
    nodeSelector = { "ingress-ready" = "true" }
    tolerations = [{
      key      = "node-role.kubernetes.io/control-plane"
      operator = "Exists"
      effect   = "NoSchedule"
    }]
    metrics = { prometheus = { serviceMonitor = { enabled = false } } }
  })]
}

resource "helm_release" "metrics_server" {
  name       = "metrics-server"
  repository = "https://kubernetes-sigs.github.io/metrics-server/"
  chart      = "metrics-server"
  version    = var.chart_versions.metrics_server
  namespace  = "kube-system"
  wait       = true

  values = [yamlencode({
    # kind kubelets use self-signed serving certs
    args = ["--kubelet-insecure-tls"]
  })]
}

resource "helm_release" "cloudnative_pg" {
  name             = "cnpg"
  repository       = "https://cloudnative-pg.github.io/charts"
  chart            = "cloudnative-pg"
  version          = var.chart_versions.cloudnative_pg
  namespace        = "cnpg-system"
  create_namespace = true
  wait             = true
}

resource "kubernetes_namespace_v1" "app" {
  for_each = toset(["linkops-dev", "linkops-prod"])

  metadata {
    name = each.key
    labels = {
      "app.kubernetes.io/part-of" = "linkops"
      "environment"               = trimprefix(each.key, "linkops-")
    }
  }
}
