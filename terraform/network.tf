# VPC 1개 + 계층 3개(web · data · ops). 계층 사이 통신은 ACL로 필요한 포트만 연다.

resource "cloudstack_vpc" "main" {
  name         = "vpc-${var.name_prefix}"
  display_text = "laundry reservation"
  cidr         = var.vpc_cidr
  vpc_offering = var.vpc_offering
  zone         = data.cloudstack_zone.this.name
}

locals {
  # 모든 계층 공통 이그레스: VPC 안쪽 전부, 밖으로는 내부 apt 미러(HTTP)와 시간 동기화만.
  # DNS는 VPC 안의 가상 라우터가 처리하므로 VPC 대역 규칙에 포함된다.
  common_egress = [
    { protocol = "all", cidr = var.vpc_cidr, ports = [] },
    { protocol = "tcp", cidr = var.apt_mirror_cidr, ports = ["80"] },
    { protocol = "udp", cidr = "0.0.0.0/0", ports = ["123"] },
  ]

  # 계층별 추가 이그레스: ops(감시 · 부하 발생기)는 LB 공인 주소로 HTTP 요청을 보내야 한다(blackbox 감시, k6).
  # 공인 주소는 VPC 대역 밖이라 이그레스 거부(egress_deny)에 막혔던 것을 12/01에 확인하고 추가했다.
  extra_egress = {
    ops = [{ protocol = "tcp", cidr = "${cloudstack_ipaddress.lb.ip_address}/32", ports = ["80"] }]
  }

  # 계층별 인바운드 규칙
  ingress = {
    web = [
      { cidr = [var.admin_cidr, var.vpc_cidr], ports = ["80"] },  # LB 경유 HTTP (사용자, loadgen)
      { cidr = [var.tier_cidrs["ops"]], ports = ["22", "9100"] }, # 관리 SSH, node_exporter
    ]
    data = [
      { cidr = [var.tier_cidrs["web"]], ports = ["5432", "6379"] },               # 앱 → DB · 캐시
      { cidr = [var.tier_cidrs["data"]], ports = ["5432"] },                      # DB 복제
      { cidr = [var.tier_cidrs["ops"]], ports = ["22", "5432", "9100", "9187"] }, # 관리, 백업, 수집
    ]
    ops = [
      { cidr = [var.admin_cidr], ports = ["22"] }, # 포트포워딩된 SSH
    ]
  }
}

resource "cloudstack_network_acl" "tier" {
  for_each    = var.tier_cidrs
  name        = "acl-${each.key}-${var.name_prefix}"
  description = "${each.key} tier"
  vpc_id      = cloudstack_vpc.main.id
}

resource "cloudstack_network_acl_rule" "tier" {
  for_each = var.tier_cidrs
  acl_id   = cloudstack_network_acl.tier[each.key].id

  dynamic "rule" {
    for_each = local.ingress[each.key]
    content {
      action       = "allow"
      cidr_list    = rule.value.cidr
      protocol     = "tcp"
      ports        = rule.value.ports
      traffic_type = "ingress"
    }
  }

  dynamic "rule" {
    for_each = concat(local.common_egress, lookup(local.extra_egress, each.key, []))
    content {
      action       = "allow"
      cidr_list    = [rule.value.cidr]
      protocol     = rule.value.protocol
      ports        = rule.value.ports
      traffic_type = "egress"
    }
  }
}

resource "cloudstack_network" "tier" {
  for_each     = var.tier_cidrs
  name         = "tier-${each.key}-${var.name_prefix}"
  display_text = "${each.key} tier"
  cidr         = each.value
  # 공용 LB는 VPC당 한 계층만 가질 수 있다 → web만 LB 포함 오퍼링
  network_offering = each.key == "web" ? "DefaultIsolatedNetworkOfferingForVpcNetworks" : "DefaultIsolatedNetworkOfferingForVpcNetworksNoLB"
  vpc_id           = cloudstack_vpc.main.id
  acl_id           = cloudstack_network_acl.tier[each.key].id
  zone             = data.cloudstack_zone.this.name
}

# 공인 IP 2개: 서비스(LB)용, 관리(SSH)용
resource "cloudstack_ipaddress" "lb" {
  vpc_id = cloudstack_vpc.main.id
  zone   = data.cloudstack_zone.this.name
}

resource "cloudstack_ipaddress" "ssh" {
  vpc_id = cloudstack_vpc.main.id
  zone   = data.cloudstack_zone.this.name
}

resource "cloudstack_loadbalancer_rule" "http" {
  name          = "lb-http-${var.name_prefix}"
  ip_address_id = cloudstack_ipaddress.lb.id
  network_id    = cloudstack_network.tier["web"].id
  algorithm     = "roundrobin"
  protocol      = "tcp"
  private_port  = 80
  public_port   = 80
  member_ids    = [for vm in module.web : vm.id]
}

resource "cloudstack_port_forward" "ssh" {
  ip_address_id = cloudstack_ipaddress.ssh.id

  forward {
    protocol           = "tcp"
    private_port       = 22
    public_port        = var.ssh_public_port
    virtual_machine_id = module.ops["ops-1"].id
  }
}

# 나가는 통신 기본 거부(11/30 추가). 사용자 ACL은 허용 규칙만 있으면 나머지 이그레스가 허용되는 것을 확인했다
# (web-1 · db-2에서 github.com · pastebin.com 200, evidence/s4/egress-check-1.txt). 규칙 번호는 만든 순서대로 붙으므로
# 허용 규칙 리소스 뒤에 만들어지도록 depends_on으로 순서를 고정해 거부 규칙이 항상 마지막 번호가 되게 한다.
resource "cloudstack_network_acl_rule" "egress_deny" {
  for_each = var.tier_cidrs
  acl_id   = cloudstack_network_acl.tier[each.key].id

  rule {
    action       = "deny"
    cidr_list    = ["0.0.0.0/0"]
    protocol     = "all"
    traffic_type = "egress"
  }

  depends_on = [cloudstack_network_acl_rule.tier]
}
