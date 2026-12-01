output "cluster_name" {
  value = kind_cluster.this.name
}

output "kube_context" {
  value = "kind-${kind_cluster.this.name}"
}

output "endpoints" {
  description = "*.localtest.me resolves to 127.0.0.1 — no /etc/hosts edits needed"
  value = {
    dev        = "http://dev.linkops.localtest.me:${var.http_port}"
    prod       = "http://linkops.localtest.me:${var.http_port}"
    argocd     = "http://argocd.localtest.me:${var.http_port}"
    grafana    = "http://grafana.localtest.me:${var.http_port}"
    prometheus = "http://prometheus.localtest.me:${var.http_port}"
  }
}
