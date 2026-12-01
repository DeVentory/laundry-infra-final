#!/usr/bin/env python3
"""제출 zip 만들기와 시크릿 점검.
- `git archive HEAD`(추적 파일만)를 읽어 `학번_이름_최종과제/` 폴더로 묶는다. 파일명은 NFC, UTF-8 플래그(맥 압축기 안 씀).
- 만든 zip을 임시 폴더에 풀어 gitleaks dir, 금지 파일 이름(tfstate · tfvars · .env · 키 · .generated · node_modules · .terraform) 검사.
사용법: python3 scripts/make_submission.py <출력 zip 경로> [<결과 기록 파일>]
"""
import io, re, subprocess, sys, tarfile, tempfile, unicodedata, zipfile, pathlib, datetime
root = pathlib.Path(__file__).resolve().parents[1]
out = pathlib.Path(sys.argv[1]); log = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else None
top = unicodedata.normalize('NFC', out.stem) + '/'
head = subprocess.run(['git', '-C', str(root), 'rev-parse', '--short', 'HEAD'], capture_output=True, text=True, check=True).stdout.strip()
dirty = subprocess.run(['git', '-C', str(root), 'status', '--porcelain'], capture_output=True, text=True).stdout.strip()
tar = tarfile.open(fileobj=io.BytesIO(subprocess.run(['git', '-C', str(root), 'archive', 'HEAD'], capture_output=True, check=True).stdout))
out.parent.mkdir(parents=True, exist_ok=True)
n = 0
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for m in tar.getmembers():
        if not m.isfile(): continue
        name = top + unicodedata.normalize('NFC', m.name)
        zi = zipfile.ZipInfo(name, date_time=datetime.datetime.now().timetuple()[:6])
        zi.compress_type = zipfile.ZIP_DEFLATED; zi.external_attr = (m.mode & 0o777) << 16
        z.writestr(zi, tar.extractfile(m).read()); n += 1
lines = [f"# 제출 zip 점검 {datetime.datetime.now():%F %T} · 커밋 {head}" + (" (작업 폴더에 커밋 안 된 변경 있음!)" if dirty else ""),
         f"zip: {out.name} · 파일 {n}개 · {out.stat().st_size:,} B"]
bad = re.compile(r'(\.tfstate|terraform\.tfvars$|\.auto\.tfvars$|(^|/)\.env(\.|$)|\.pem$|\.key$|id_(rsa|ed25519)|\.generated/|node_modules/|\.terraform/|secrets\.env)')
with zipfile.ZipFile(out) as z:
    names = z.namelist()
    flagged = [x for x in names if bad.search(x)]
    nonnfc = [x for x in names if unicodedata.normalize('NFC', x) != x]
    with tempfile.TemporaryDirectory() as d:
        z.extractall(d)
        r = subprocess.run(['gitleaks', 'dir', '--no-banner', '--redact', '--exit-code', '0', d], capture_output=True, text=True)
        gl = [l for l in (r.stdout + r.stderr).splitlines() if 'leaks' in l or 'scanned' in l]
lines += [f"금지 파일 이름: {len(flagged)}개 {flagged[:5]}", f"NFC 아닌 이름: {len(nonnfc)}개",
          "gitleaks dir(압축 푼 내용): " + ' / '.join(re.sub(r'\x1b\[[0-9;]*m', '', l).split('INF ')[-1].split('WRN ')[-1] for l in gl)]
print('\n'.join(lines))
if log: log.write_text('\n'.join(lines) + '\n', encoding='utf-8')
