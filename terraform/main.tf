# 세탁실 예약 서비스 인프라 (루트 모듈)
#
# 파일 구성
#   versions.tf  provider와 버전 고정
#   variables.tf 입력 변수 (값은 terraform.tfvars · *.auto.tfvars, 저장소 제외)
#   data.tf      존 · 템플릿 조회
#   network.tf   VPC, 계층 3개, ACL, 공인 IP, LB, 포트포워딩
#   compute.tf   역할별 VM (modules/vm)
#   outputs.tf   서비스 주소, 접속 명령, 사설 IP
