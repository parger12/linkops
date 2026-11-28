variable "cluster_name" {
  description = "Name of the kind cluster"
  type        = string
  default     = "linkops"
}

variable "node_image" {
  description = "kindest/node image (pinned by digest for reproducibility)"
  type        = string
  default     = "kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed"
}

variable "worker_count" {
  description = "Number of worker nodes"
  type        = number
  default     = 2

  validation {
    condition     = var.worker_count >= 1 && var.worker_count <= 5
    error_message = "worker_count must be between 1 and 5."
  }
}

variable "http_port" {
  description = "Host port mapped to the ingress controller (HTTP)"
  type        = number
  default     = 8080
}

variable "chart_versions" {
  description = "Pinned Helm chart versions for platform add-ons"
  type        = map(string)
  default = {
    traefik        = "43.0.0"
    metrics_server = "3.14.0"
    cloudnative_pg = "0.29.2"
  }
}
