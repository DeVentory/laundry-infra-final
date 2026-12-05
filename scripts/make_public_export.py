#!/usr/bin/env python3
"""공개 저장소용 사본 만들기: HEAD를 내보내고 문서 · 증거의 내부 IP와 학번을 가린다(이름은 둔다).
- IP: 10.x.x.x → 10.0.x.x 형식, 192.168.a.b → 192.168.a.x (CIDR '/..'는 그대로), Terraform 코드(terraform/)의 IP는 동작에 필요해 그대로.
- 학번: 모든 텍스트 파일에서 <학번>으로, 캡처 PNG(VM 이름 범례)는 범례를 다시 그린다.
- 시연 영상 폴더(evidence/demo/)는 가릴 수 없어 공개 사본에서 뺀다.
사용법: MASK_SID=<가릴 학번 8자리> python3 scripts/make_public_export.py <출력 폴더>   (출력 폴더는 비어 있어야 함)
- 학번은 코드에 적지 않고 환경 변수로만 받는다(12/02: 나눠 적은 문자열이 공개 사본에 그대로 남은 사고 뒤 바꿈).
  숫자 사이에 따옴표 · 공백 같은 글자가 끼어 나뉜 형태도 함께 가린다."""
import io, os, re, subprocess, sys, tarfile, pathlib, collections
SID = os.environ.get('MASK_SID', '')
if not re.fullmatch(r'\d{8}', SID):
    sys.exit('MASK_SID 환경 변수에 가릴 학번(숫자 8자리)을 넣어 실행하세요')
SID_RE = re.compile(re.escape(SID[:4]) + r'\D{0,8}' + re.escape(SID[4:]))   # 붙어 있거나 나뉘어 적힌 학번
TMP_RE = re.compile(r'/private/tmp/' r'claude-[^\s"\']+')   # 두 조각으로 적어 이 줄 자체가 가림 처리에 걸리지 않게 함
HOME = os.path.expanduser('~')
root = pathlib.Path(__file__).resolve().parents[1]
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=False)
tarfile.open(fileobj=io.BytesIO(subprocess.run(['git', '-C', str(root), 'archive', 'HEAD'], capture_output=True, check=True).stdout)).extractall(out)
# 시연 영상은 화면에 내부 IP · 학번이 보여 가릴 수 없으므로 공개 사본에서 뺀다(제출 zip에만 넣음, 12/05)
import shutil
if (out / 'evidence/demo').exists(): shutil.rmtree(out / 'evidence/demo')
ip = re.compile(r'(?<![\d.])(10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.(?!0(?!\d))\d{1,3}|220\.149\.\d{1,3}\.\d{1,3})(?!\d|/\d)')
def mask_ip(m):
    p = m.group(1).split('.')
    return f'192.168.{p[2]}.x' if m.group(1).startswith('192.168.') else f'{p[0]}.{p[1]}.x.x'
st = collections.Counter()
for f in out.rglob('*'):
    if not f.is_file() or f.suffix == '.png': continue
    try: t = f.read_text(encoding='utf-8')
    except Exception: continue
    n = t
    if f.relative_to(out).parts[0] != 'terraform':
        n, k = ip.subn(mask_ip, n); st['IP'] += k
        # /32는 호스트 주소라 가린다(대역 표기 /24 · /16은 설계 정보라 둔다)
        n, k = re.subn(r'(?<![\d.])(10|192)\.(\d{1,3})\.\d{1,3}\.\d{1,3}/32', lambda m: (f'192.168.x.x/32' if m.group(1) == '192' else '10.0.x.x/32'), n); st['IP/32'] += k
    n, k = SID_RE.subn('<학번>', n); st['학번'] += k
    n2 = TMP_RE.sub('<임시 경로>', n); n2 = n2.replace(HOME, '~')
    if n2 != n: st['경로'] += 1; n = n2
    if n != t: f.write_text(n, encoding='utf-8')
# 캡처: VM 이름 범례(호스트 이름에 학번)를 다시 그림
from PIL import Image, ImageDraw, ImageFont
font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial.ttf', 12)
names = ['web-2', 'web-1', 'ops-1', 'loadgen-1', 'db-2', 'db-1', 'cache-1']
for name in ('c2-cpu-direct-load.png', 'c5-cpu-lb-ramp.png'):
    p = out / 'evidence/captures' / name
    im = Image.open(p).convert('RGB'); d = ImageDraw.Draw(im)
    bg = im.getpixel((300, 760))
    for i, n in enumerate(names):
        y = 768 + round(i * 17.9)
        d.rectangle([116, y - 8, 330, y + 8], fill=bg)
        d.text((118, y - 7), '{nodename="%s-<ID>"}' % n, fill=(255, 255, 255), font=font)
    im.save(p); st['캡처'] += 1
# 리포트 HTML · PDF는 가린 MD와 가린 캡처로 다시 만든다(원본 PDF에는 학번 · 원본 캡처가 들어 있음)
skipped = []
subprocess.run([sys.executable, str(out / 'scripts/build_report_html.py')], check=True, capture_output=True)
chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
import tempfile
with tempfile.TemporaryDirectory() as prof:
    subprocess.run([chrome, '--headless=new', '--disable-gpu', f'--user-data-dir={prof}', '--virtual-time-budget=25000',
                    '--no-pdf-header-footer', f'--print-to-pdf={out / "docs/REPORT.pdf"}', (out / 'docs/REPORT.html').as_uri()],
                   check=True, capture_output=True)
st['PDF 재생성'] += 1
# 가림 처리하지 못한 바이너리 목록(PNG · PDF는 위에서 처리)
for f in out.rglob('*'):
    if f.is_file() and f.suffix not in ('.png', '.pdf'):
        try: f.read_text(encoding='utf-8')
        except Exception: skipped.append(str(f.relative_to(out)))
print(dict(st))
print('가림 처리 못 한 바이너리:', skipped)
pdf_left = [str(f.relative_to(out)) for f in out.rglob('*.pdf')
            if SID_RE.search(subprocess.run(['pdftotext', str(f), '-'], capture_output=True, text=True).stdout)]
print('PDF 텍스트에 학번 남음:', pdf_left)
left = [str(f.relative_to(out)) for f in out.rglob('*') if f.is_file() and f.suffix != '.png' and SID_RE.search(f.read_text(encoding='utf-8', errors='ignore'))]
print('학번 남은 파일:', left)
