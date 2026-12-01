# 역할 하나를 맡는 VM. 공통 초기 설정(MTU, apt 미러, SSH 키, 기본 패키지)은 cloud-init 템플릿 하나로 관리한다.
resource "cloudstack_instance" "this" {
  name             = var.name
  display_name     = var.name
  service_offering = var.service_offering
  network_id       = var.network_id
  template         = var.template_id
  zone             = var.zone
  root_disk_size   = var.root_disk_size
  expunge          = true

  user_data = templatefile("${path.module}/cloud-init.tftpl", {
    role            = var.role
    packages        = var.packages
    ssh_public_keys = var.ssh_public_keys
    apt_mirror      = var.apt_mirror
    mtu             = var.mtu
  })
}
