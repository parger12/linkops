# ---------------------------------------------------------------------------
# Observability: Prometheus + Alertmanager + Grafana (kube-prometheus-stack),
# Loki for logs and Grafana Alloy shipping pod logs to it.
# App charts contribute their own ServiceMonitors, PrometheusRules and
# dashboards (ConfigMaps labelled grafana_dashboard=1).
# ---------------------------------------------------------------------------

resource "kubernetes_namespace_v1" "monitoring" {
  metadata {
    name = "monitoring"
  }
}

resource "helm_release" "kube_prometheus_stack" {
  name       = "kube-prometheus-stack"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"
  version    = var.chart_versions.kube_prometheus_stack
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  wait       = true
  timeout    = 900 # pulls ~10 images on first run

  values = [templatefile("${path.module}/values/kube-prometheus-stack.yaml", {
    grafana_admin_password = var.grafana_admin_password
  })]

  depends_on = [helm_release.traefik]
}

resource "helm_release" "loki" {
  name       = "loki"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "loki"
  version    = var.chart_versions.loki
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  wait       = true
  timeout    = 600

  values = [file("${path.module}/values/loki.yaml")]
}

resource "helm_release" "alloy" {
  name       = "alloy"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "alloy"
  version    = var.chart_versions.alloy
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  wait       = true

  values = [file("${path.module}/values/alloy.yaml")]

  depends_on = [helm_release.loki]
}
