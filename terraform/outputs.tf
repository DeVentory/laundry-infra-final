output "service_url" {
  description = "서비스 주소 (LB)"
  value       = "http://${cloudstack_ipaddress.lb.ip_address}/"
}

output "ssh_command" {
  description = "관리 접속 명령 (ops-1). 다른 VM은 -J로 경유"
  value       = "ssh -p ${var.ssh_public_port} ubuntu@${cloudstack_ipaddress.ssh.ip_address}"
}

output "private_ips" {
  description = "VM별 사설 IP"
  value = merge(
    { for k, m in module.web : k => m.ip_address },
    { for k, m in module.data : k => m.ip_address },
    { for k, m in module.ops : k => m.ip_address },
  )
}

output "vpc_id" {
  description = "VPC ID"
  value       = cloudstack_vpc.main.id
}
