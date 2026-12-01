#!/usr/bin/env python3
"""Policy as Code: terraform plan JSON을 검사한다(외부 도구 없이 표준 라이브러리만).

사용법: terraform show -json tf.plan | python3 policies/check_plan.py [--limits policies/limits.json]
  - 결과는 규칙별 PASS / FAIL / WARN. FAIL이 하나라도 있으면 종료 코드 1 → apply하지 않는다.
  - 의도한 전체 삭제(destroy plan)는 ALLOW_DESTROY=1 환경 변수로만 통과시킨다.
  - plan JSON의 variables에는 API 키가 들어 있으므로 이 스크립트는 그 부분을 읽지도 출력하지도 않는다.
"""
import ipaddress, json, os, sys

def load_limits(argv):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'limits.json')
    if '--limits' in argv:
        path = argv[argv.index('--limits') + 1]
    return json.load(open(path, encoding='utf-8'))

def changes(plan):
    """(주소, 유형, 동작 목록, 변경 후 값). 삭제만 되는 자원은 변경 전 값을 쓴다."""
    for rc in plan.get('resource_changes', []):
        if rc.get('mode') != 'managed':
            continue
        ch = rc['change']
        after = ch.get('after') or ch.get('before') or {}
        yield rc['address'], rc['type'], ch['actions'], after

def alive(actions):
    return actions != ['delete']

def acl_rules(plan):
    for addr, typ, actions, v in changes(plan):
        if typ == 'cloudstack_network_acl_rule' and alive(actions):
            for r in v.get('rule') or []:
                yield addr, r

def check(plan, L):
    res = []  # (규칙, 상태, 설명)
    vpc = ipaddress.ip_network(L['vpc_cidr'])

    # P1 들어오는 규칙에 0.0.0.0/0 금지, VPC 밖 출발지는 /32(관리자 한 곳)만
    bad = []
    for addr, r in acl_rules(plan):
        if r.get('traffic_type') != 'ingress':
            continue
        for c in r.get('cidr_list') or []:
            n = ipaddress.ip_network(c, strict=False)
            if n.prefixlen == 0 or (not n.subnet_of(vpc) and n.prefixlen != 32):
                bad.append(f"{addr} {c} ports={r.get('ports')}")
    res.append(('P1 외부 인바운드는 /32만, 0.0.0.0/0 금지', 'FAIL' if bad else 'PASS', bad))

    # P2 나가는 '허용' 규칙의 0.0.0.0/0은 허용 목록(NTP)만(거부 규칙은 제외)
    bad = []
    allowed = {(a['protocol'], tuple(a['ports'])) for a in L['egress_any_allowed']}
    for addr, r in acl_rules(plan):
        if r.get('traffic_type') == 'egress' and r.get('action', 'allow') != 'deny' and '0.0.0.0/0' in (r.get('cidr_list') or []):
            if (r.get('protocol'), tuple(r.get('ports') or [])) not in allowed:
                bad.append(f"{addr} {r.get('protocol')} ports={r.get('ports')}")
    res.append(('P2 0.0.0.0/0 이그레스는 NTP(udp 123)만', 'FAIL' if bad else 'PASS', bad))

    # P3 VM은 삭제 시 완전 삭제(expunge = true). 11/30 import한 VM이 Destroyed로 남아 이름 충돌한 사고 재발 방지
    bad = [a for a, t, act, v in changes(plan) if t == 'cloudstack_instance' and alive(act) and v.get('expunge') is not True]
    res.append(('P3 모든 VM expunge = true', 'FAIL' if bad else 'PASS', bad))

    # P4 VM 자원 합계가 과제 예산 안(다른 과목 VM 몫 제외)
    vcpu = mem = 0; bad = []
    for a, t, act, v in changes(plan):
        if t == 'cloudstack_instance' and alive(act):
            o = L['offerings'].get(v.get('service_offering'))
            if not o:
                bad.append(f"{a} 알 수 없는 오퍼링 {v.get('service_offering')}"); continue
            vcpu += o['vcpu']; mem += o['memory_gib']
    if vcpu > L['budget']['vcpu'] or mem > L['budget']['memory_gib']:
        bad.append(f"합계 {vcpu} vCPU · {mem} GiB > 예산 {L['budget']['vcpu']} · {L['budget']['memory_gib']}")
    res.append((f"P4 VM 합계 ≤ {L['budget']['vcpu']} vCPU · {L['budget']['memory_gib']} GiB (계획 {vcpu} · {mem})", 'FAIL' if bad else 'PASS', bad))

    # P5 VPC는 가상 라우터 이중화 오퍼링
    bad = [f"{a} {v.get('vpc_offering')}" for a, t, act, v in changes(plan)
           if t == 'cloudstack_vpc' and alive(act) and 'redundant' not in str(v.get('vpc_offering', '')).lower()]
    res.append(('P5 VPC = Redundant VPC offering', 'FAIL' if bad else 'PASS', bad))

    # P6 web VM 최소 대수(이중화)
    webs = [a for a, t, act, v in changes(plan) if t == 'cloudstack_instance' and alive(act) and str(v.get('name', '')).startswith('web-')]
    has_vm = any(t == 'cloudstack_instance' and alive(act) for a, t, act, v in changes(plan))
    ok = len(webs) >= L['min_web'] or not has_vm
    res.append((f"P6 web VM ≥ {L['min_web']}대 (계획 {len(webs)})", 'PASS' if ok else 'FAIL', [] if ok else webs))

    # P8 모든 ACL에 나가는 통신 전부 거부(deny 0.0.0.0/0 egress) 규칙이 있어야 한다(허용 목록 방식이 실제로 막히게)
    acls = {a.split('[')[1].split(']')[0] if '[' in a else a for a, t, act, v in changes(plan) if t == 'cloudstack_network_acl' and alive(act)}
    denied = set()
    for a, t, act, v in changes(plan):
        if t == 'cloudstack_network_acl_rule' and alive(act):
            for r in v.get('rule') or []:
                if r.get('traffic_type') == 'egress' and r.get('action') == 'deny' and '0.0.0.0/0' in (r.get('cidr_list') or []) and r.get('protocol') == 'all':
                    denied.add(a.split('[')[1].split(']')[0] if '[' in a else a)
    missing = sorted(acls - denied)
    res.append(('P8 계층마다 이그레스 전체 거부 규칙', 'FAIL' if missing else 'PASS', [f"ACL {m}에 거부 규칙 없음" for m in missing]))

    # P7 삭제 · 교체 감시: DB VM · VPC 삭제는 ALLOW_DESTROY=1 없이 금지, 나머지 삭제는 경고
    deny, warn = [], []
    allow = os.environ.get('ALLOW_DESTROY') == '1'
    for a, t, act, v in changes(plan):
        if 'delete' not in act:
            continue
        kind = '교체' if 'create' in act else '삭제'
        protected = t == 'cloudstack_vpc' or (t == 'cloudstack_instance' and
                    any(str(v.get('name', '')).startswith(p) for p in L['protected_name_prefixes']))
        (deny if protected and not allow else warn).append(f"{kind}: {a}")
    res.append(('P7 DB VM · VPC 삭제/교체 금지(ALLOW_DESTROY=1일 때만)', 'FAIL' if deny else 'PASS', deny))
    if warn:
        res.append(('P7w 삭제/교체 포함(확인 필요)', 'WARN', warn))
    return res

def main():
    plan = json.load(sys.stdin)
    res = check(plan, load_limits(sys.argv))
    for name, status, details in res:
        print(f"[{status}] {name}")
        for d in details:
            print(f"    - {d}")
    fails = sum(1 for _, s, _ in res if s == 'FAIL')
    print(f"결과: FAIL {fails} · WARN {sum(1 for _, s, _ in res if s == 'WARN')} · PASS {sum(1 for _, s, _ in res if s == 'PASS')}")
    sys.exit(1 if fails else 0)

if __name__ == '__main__':
    main()
