variable "name" {
  description = "VM 이름"
  type        = string
}

variable "role" {
  description = "역할 (web · db · cache · ops · loadgen). /etc/laundry-role에 기록"
  type        = string
}

variable "network_id" {
  description = "붙일 계층 네트워크 ID"
  type        = string
}

variable "service_offering" {
  description = "컴퓨트 오퍼링 이름"
  type        = string
}

variable "template_id" {
  description = "OS 템플릿 ID"
  type        = string
}

variable "zone" {
  description = "존 이름"
  type        = string
}

variable "root_disk_size" {
  description = "루트 디스크 크기(GiB)"
  type        = number
}

variable "packages" {
  description = "cloud-init으로 설치할 패키지"
  type        = list(string)
  default     = []
}

variable "ssh_public_keys" {
  description = "SSH 공개키 목록"
  type        = list(string)
}

variable "apt_mirror" {
  description = "apt 미러 URI"
  type        = string
}

variable "mtu" {
  description = "인터페이스 MTU"
  type        = number
}
