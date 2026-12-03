variable "env" {
  type = string
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "allowed_cidr" {
  type    = string
  default = "0.0.0.0/0"
}

variable "log_retention_days" {
  type    = number
  default = 7
}

variable "app_image" {
  type = string
}