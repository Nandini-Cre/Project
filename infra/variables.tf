variable "project_name" {
  type    = string
  default = "snapshot-delete"
}

variable "aws_region" {
  type    = string
  default = "us-west-2"
}

variable "az" {
  type    = string
  default = "us-west-2a"
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  type    = string
  default = "10.20.1.0/24"
}

variable "private_subnet_cidr" {
  type    = string
  default = "10.20.2.0/24"
}

variable "retention_days" {
  type    = number
  default = 365
}

variable "dry_run" {
  type    = bool
  default = true
}

variable "skip_tag_key" {
  type    = string
  default = "DoNotDelete"
}

variable "enable_schedule" {
  type    = bool
  default = true
}

# daily at 06:00 UTC
variable "schedule_expression" {
  type    = string
  default = "cron(0 6 * * ? *)"
}
