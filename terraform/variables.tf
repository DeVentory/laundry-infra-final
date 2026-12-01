# ---- 접속 정보 (값은 terraform.tfvars에만, 저장소에는 올리지 않는다) ----
variable "api_url" {
  description = "CloudStack API 엔드포인트"
  type        = string
  default     = "https://dku.kloud.zone/client/api"
}

variable "api_key" {
  description = "CloudStack API Key"
  type        = string
  sensitive   = true
}

variable "secret_key" {
  description = "CloudStack Secret Key"
  type        = string
  sensitive   = true
}

# ---- 이름 · 위치 ----
variable "name_prefix" {
  description = "자원 이름 접미사 (학번)"
  type        = string
}

variable "zone" {
  description = "존 이름"
  type        = string
  default     = "DKU"
}

# ---- 네트워크 ----
variable "vpc_offering" {
  description = "VPC 오퍼링. 가상 라우터 이중화를 위해 Redundant를 쓴다 (권한 시험 V1·V5·V7)"
  type        = string
  default     = "Redundant VPC offering"
}

variable "vpc_cidr" {
  description = "VPC 전체 대역"
  type        = string
  default     = "192.168.0.0/16"
}

variable "tier_cidrs" {
  description = "계층별 대역"
  type        = map(string)
  default = {
    web  = "192.168.10.0/24"
    data = "192.168.20.0/24"
    ops  = "192.168.30.0/24"
  }
}

variable "admin_cidr" {
  description = "외부에서 들어오는 접속을 허용할 출발지 (VPN 경유 주소). 0.0.0.0/0은 정책으로 막는다"
  type        = string

  validation {
    condition     = var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr에 0.0.0.0/0을 쓸 수 없다."
  }
}

variable "ssh_public_port" {
  description = "ops-1 SSH 포트포워딩의 공인 포트"
  type        = number
  default     = 2222
}

variable "apt_mirror" {
  description = "apt 미러. 내부 미러로 고정하면 외부 HTTP 이그레스가 필요 없다"
  type        = string
  default     = "http://10.0.10.55/ubuntu"
}

variable "apt_mirror_cidr" {
  description = "apt 미러 주소 (이그레스 허용 대상)"
  type        = string
  default     = "10.0.10.55/32"
}

variable "mtu" {
  description = "VM 인터페이스 MTU. VPC 경로 MTU가 1450이라 낮춘다 (권한 시험에서 발견)"
  type        = number
  default     = 1450
}

# ---- VM ----
variable "web_count" {
  description = "웹 서버 대수 (수평 확장 시험 때 3)"
  type        = number
  default     = 2

  validation {
    condition     = var.web_count >= 2 && var.web_count <= 4
    error_message = "web_count는 2~4대로 둔다 (이중화 최소 2, 예산 상한 4)."
  }
}

variable "offerings" {
  description = "역할별 컴퓨트 오퍼링"
  type        = map(string)
  default = {
    web     = "Small"
    db      = "Medium"
    cache   = "Small"
    ops     = "Small"
    loadgen = "Medium"
  }
}

variable "root_disk_size" {
  description = "루트 디스크 크기(GiB)"
  type        = number
  default     = 20
}

variable "ssh_public_keys" {
  description = "VM에 넣을 SSH 공개키 목록. 비밀번호 로그인은 끈다"
  type        = list(string)
}
