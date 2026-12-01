# 역할별 VM. 기본 패키지만 설치하고, 앱 배포와 DB 복제 설정은 config/ 스크립트로 따로 한다.
locals {
  common_vm = {
    template_id     = data.cloudstack_template.ubuntu.id
    zone            = data.cloudstack_zone.this.name
    root_disk_size  = var.root_disk_size
    ssh_public_keys = var.ssh_public_keys
    apt_mirror      = var.apt_mirror
    mtu             = var.mtu
  }

  web_vms = { for i in range(var.web_count) : "web-${i + 1}" => {} }

  data_vms = {
    "db-1"    = { role = "db", offering = var.offerings["db"], packages = ["postgresql", "prometheus-postgres-exporter"] }
    "db-2"    = { role = "db", offering = var.offerings["db"], packages = ["postgresql", "prometheus-postgres-exporter"] }
    "cache-1" = { role = "cache", offering = var.offerings["cache"], packages = ["valkey-server"] }
  }

  ops_vms = {
    "ops-1"     = { role = "ops", offering = var.offerings["ops"], packages = ["prometheus", "prometheus-blackbox-exporter", "postgresql-client"] }
    "loadgen-1" = { role = "loadgen", offering = var.offerings["loadgen"], packages = [] }
  }
}

module "web" {
  source   = "./modules/vm"
  for_each = local.web_vms

  name             = "${each.key}-${var.name_prefix}"
  role             = "web"
  network_id       = cloudstack_network.tier["web"].id
  service_offering = var.offerings["web"]
  packages         = ["nginx", "nodejs"]

  template_id     = local.common_vm.template_id
  zone            = local.common_vm.zone
  root_disk_size  = local.common_vm.root_disk_size
  ssh_public_keys = local.common_vm.ssh_public_keys
  apt_mirror      = local.common_vm.apt_mirror
  mtu             = local.common_vm.mtu

  depends_on = [cloudstack_network_acl_rule.tier]
}

module "data" {
  source   = "./modules/vm"
  for_each = local.data_vms

  name             = "${each.key}-${var.name_prefix}"
  role             = each.value.role
  network_id       = cloudstack_network.tier["data"].id
  service_offering = each.value.offering
  packages         = each.value.packages

  template_id     = local.common_vm.template_id
  zone            = local.common_vm.zone
  root_disk_size  = local.common_vm.root_disk_size
  ssh_public_keys = local.common_vm.ssh_public_keys
  apt_mirror      = local.common_vm.apt_mirror
  mtu             = local.common_vm.mtu

  depends_on = [cloudstack_network_acl_rule.tier]
}

module "ops" {
  source   = "./modules/vm"
  for_each = local.ops_vms

  name             = "${each.key}-${var.name_prefix}"
  role             = each.value.role
  network_id       = cloudstack_network.tier["ops"].id
  service_offering = each.value.offering
  packages         = each.value.packages

  template_id     = local.common_vm.template_id
  zone            = local.common_vm.zone
  root_disk_size  = local.common_vm.root_disk_size
  ssh_public_keys = local.common_vm.ssh_public_keys
  apt_mirror      = local.common_vm.apt_mirror
  mtu             = local.common_vm.mtu

  depends_on = [cloudstack_network_acl_rule.tier]
}
