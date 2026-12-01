#!/bin/zsh
# plan을 만들고 정책 검사(Policy as Code)를 통과할 때만 그 plan 파일을 남긴다.
# 사용법: scripts/plan-check.sh [-destroy]   → 통과 시 terraform/tf.plan 생성(키 포함, .gitignore 대상), 실패 시 삭제
# plan JSON(variables에 API 키 포함)은 디스크에 저장하지 않고 파이프로만 넘긴다.
set -euo pipefail
cd ${0:A:h:h}/terraform
T=${TF_BIN:-$(command -v terraform || echo ~/.local/bin/terraform)}
trap 'rm -f tf.plan tf.plan.log' EXIT   # 정책 통과 때만 아래에서 해제
$T fmt -check -recursive
$T validate -no-color | grep -v "^$"
rm -f tf.plan   # 이전 plan으로 "통과"가 나오지 않게
$T plan -input=false -no-color -parallelism=1 ${1:-} -out=tf.plan > tf.plan.log 2>&1 || { tail -20 tf.plan.log; rm -f tf.plan tf.plan.log; echo "plan 실패"; exit 1; }
grep -E '^Plan:|No changes' tf.plan.log; rm -f tf.plan.log
if $T show -json tf.plan | python3 -I policies/check_plan.py; then
  trap - EXIT; rm -f tf.plan.log
  echo "정책 통과 → apply 가능: terraform apply -parallelism=1 tf.plan (apply 뒤 tf.plan 삭제: API 키 포함)"
else
  rm -f tf.plan; echo "정책 위반 → plan 삭제(apply 금지)"; exit 1
fi
