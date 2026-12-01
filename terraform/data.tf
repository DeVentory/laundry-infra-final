data "cloudstack_zone" "this" {
  filter {
    name  = "name"
    value = var.zone
  }
}

data "cloudstack_template" "ubuntu" {
  template_filter = "featured"
  filter {
    name  = "name"
    value = "^Ubuntu_24.04$"
  }
}
