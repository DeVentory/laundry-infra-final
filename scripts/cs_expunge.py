#!/usr/bin/env python3
"""Destroyed 상태로 남은 VM을 완전 삭제(expungeVirtualMachine)한다.
키는 terraform.tfvars에서 읽기만 하고 화면에 출력하지 않는다. 출력은 VM ID·상태·작업 결과뿐.
사용법: python3 -I scripts/cs_expunge.py <tfvars 경로> <VM ID> [<VM ID> ...]
"""
import base64, hashlib, hmac, json, re, sys, time, urllib.parse, urllib.request

API_URL = "https://dku.kloud.zone/client/api"

def load_keys(path):
    text = open(path, encoding="utf-8").read()
    get = lambda k: re.search(rf'^\s*{k}\s*=\s*"([^"]+)"', text, re.M).group(1)
    return get("api_key"), get("secret_key")

def call(api_key, secret, command, **params):
    params.update(command=command, apikey=api_key, response="json")
    q = "&".join(f"{k}={urllib.parse.quote(str(v), safe='*')}" for k, v in sorted(params.items()))
    sig = base64.b64encode(hmac.new(secret.encode(), q.lower().encode(), hashlib.sha1).digest()).decode()
    url = f"{API_URL}?{q}&signature={urllib.parse.quote(sig, safe='')}"
    try:
        with urllib.request.urlopen(url, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        body = json.load(e)
        resp = next(iter(body.values()))
        return {"error": resp.get("errortext", "unknown"), "code": resp.get("errorcode")}

def main():
    api_key, secret = load_keys(sys.argv[1])
    for vm in sys.argv[2:]:
        lst = call(api_key, secret, "listVirtualMachines", id=vm, listall="true")
        vms = lst.get("listvirtualmachinesresponse", {}).get("virtualmachine", [])
        state = vms[0]["state"] if vms else "(목록에 없음)"
        name = vms[0]["name"] if vms else "-"
        print(f"{vm} {name} 현재 상태: {state}")
        if state != "Destroyed":
            print("  → Destroyed가 아니므로 건너뜀")
            continue
        r = call(api_key, secret, "expungeVirtualMachine", id=vm)
        if "error" in r:
            print(f"  → 실패: {r['code']} {r['error']}")
            continue
        job = r["expungevirtualmachineresponse"]["jobid"]
        for _ in range(60):
            time.sleep(3)
            j = call(api_key, secret, "queryAsyncJobResult", jobid=job)["queryasyncjobresultresponse"]
            if j["jobstatus"] != 0:
                ok = j["jobstatus"] == 1
                print("  → expunge 성공" if ok else f"  → expunge 실패: {j.get('jobresult', {}).get('errortext')}")
                break
        else:
            print("  → 시간 초과(작업은 계속 진행 중일 수 있음)")

if __name__ == "__main__":
    main()
