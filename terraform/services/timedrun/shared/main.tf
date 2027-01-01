module "service_ecr" {
  source       = "../../../modules/service-ecr"
  service_name = var.service_name
  default_tags = var.default_tags
}
