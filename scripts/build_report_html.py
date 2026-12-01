#!/usr/bin/env python3
"""docs/REPORT.md → docs/REPORT.html (브라우저에서 marked로 렌더, mermaid 도식 포함). PDF는 이 HTML을 Chrome으로 인쇄한다."""
import html, pathlib
root = pathlib.Path(__file__).resolve().parents[1]
md = (root / 'docs/REPORT.md').read_text(encoding='utf-8')
page = f"""<!doctype html><html lang="ko"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>세탁실 예약 서비스 인프라 — 최종 과제 리포트</title>
<style>
  @page {{ size: A4; margin: 16mm 14mm; }}
  body {{ font-family: "Pretendard", "Apple SD Gothic Neo", "Noto Sans KR", sans-serif; font-size: 10.5pt; line-height: 1.6; color: #1a1a1a; max-width: 900px; margin: 0 auto; padding: 24px; }}
  h1 {{ font-size: 20pt; border-bottom: 2px solid #333; padding-bottom: 6px; }}
  h2 {{ font-size: 15pt; margin-top: 28px; border-bottom: 1px solid #bbb; padding-bottom: 4px; break-after: avoid; }}
  h3 {{ font-size: 12pt; margin-top: 18px; break-after: avoid; }}
  table {{ border-collapse: collapse; width: 100%; margin: 8px 0; font-size: 9pt; break-inside: avoid; }}
  th, td {{ border: 1px solid #bbb; padding: 4px 6px; vertical-align: top; word-break: keep-all; overflow-wrap: anywhere; }}
  td:first-child, th:first-child {{ min-width: 4.5em; }}
  p:has(+ table), p:has(+ pre), p:has(+ .mermaid) {{ break-after: avoid; }}
  th {{ background: #f0f0f0; }}
  code {{ font-family: "D2Coding", "SF Mono", Menlo, monospace; font-size: 9pt; background: #f4f4f4; padding: 0 3px; border-radius: 3px; }}
  pre {{ background: #f6f6f6; padding: 8px; border-radius: 4px; white-space: pre-wrap; word-break: break-all; break-inside: avoid; }}
  pre code {{ background: none; padding: 0; }}
  .mermaid {{ text-align: center; margin: 10px 0; break-inside: avoid; }}
  img {{ max-width: 100%; border: 1px solid #ddd; break-inside: avoid; }}
  hr {{ border: none; border-top: 1px solid #ddd; }}
</style>
<script src="https://cdn.jsdelivr.net/npm/marked@12.0.2/marked.min.js"></script>
<script src="https://cdn.jsdelivr.net/npm/mermaid@10.9.8/dist/mermaid.min.js"></script>
</head><body><div id="content">불러오는 중…</div>
<script id="md" type="text/plain">{html.escape(md)}</script>
<script>
  const src = new DOMParser().parseFromString(document.getElementById('md').textContent, 'text/html').documentElement.textContent;
  const r = new marked.Renderer();
  const code = r.code.bind(r);
  r.code = (c, lang) => lang === 'mermaid' ? '<div class="mermaid">' + c + '</div>' : code(c, lang);
  document.getElementById('content').innerHTML = marked.parse(src, {{ renderer: r }});
  mermaid.initialize({{ startOnLoad: false, theme: 'neutral', fontFamily: 'Apple SD Gothic Neo, sans-serif' }});
  mermaid.run().then(() => document.body.setAttribute('data-ready', '1'));
</script></body></html>"""
(root / 'docs/REPORT.html').write_text(page, encoding='utf-8')
print('docs/REPORT.html')
