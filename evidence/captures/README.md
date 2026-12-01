# 캡처 목록 (Prometheus, headless Chrome, 2026-12-01 촬영)

- 시간축은 UTC(KST = UTC+9). IP가 보이지 않도록 범례를 `label_replace`(LB) · `node_uname_info`의 호스트 이름(VM)으로 바꿔 조회했다.

| 파일 | 내용 | 리포트 |
| --- | --- | --- |
| c1-lb-overload-outage.png | LB `/healthz` blackbox 성공(1)/실패(0), 11/30 12:40\~13:10 UTC. 12:51 · 12:53 짧은 실패, 12:57:10\~13:01:55 과부하 뒤 약 4분 45초 무응답 | 4.1, 4.3 |
| c2-cpu-direct-load.png | VM별 CPU, 11/30 12:58\~13:13 UTC. 13:05\~13:10 web-1 직접 부하(200→1,600/s)에서 web-1만 약 100%, 13:11 2,400/s | 4.1 |
| c3-slo-steady-probe.png | LB `/healthz` 성공, 평상시 초당 50건 30분(13:33\~14:04 UTC) 동안 계속 1 | 4.3 |
| c4-slo-steady-duration.png | 같은 구간 blackbox 응답 시간 | 4.3 |
| c5-cpu-lb-ramp.png | VM별 CPU, 11/30 11:15\~12:00 UTC. 11:41\~11:50 LB 경유 800\~3,200/s에서 web 2대 약 100%, loadgen 최대 약 85% | 4.1 |
| c6-alert-rules.png | Prometheus 알림 규칙 7개(평상시 모두 비활성), 12/01 촬영 | 4.5 |
