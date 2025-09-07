
variable "project_name" { default = "cloud-cost-autoshutdown" }
variable "region"       { default = "ap-south-1" }
variable "schedule_cron" {
  description = "EventBridge cron in UTC (e.g. 30 14 * * ? * for 20:00 Asia/Kolkata)"
  default = "cron(30 14 * * ? *)"
}
variable "grafana_allowed_cidr" {
  description = "Your IP/CIDR allowed to reach Grafana (port 3000)"
  type = string
}
variable "vpc_id" { type = string }
variable "private_subnet_ids" { type = list(string) }
variable "public_subnet_id" { type = string }

variable "create_artifacts_bucket" { default = true }
variable "artifacts_bucket_name" { default = null }
