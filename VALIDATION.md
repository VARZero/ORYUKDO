# 검증 결과와 범위

## 게시할 소스의 독립 회귀 검증

2026-11-08, Verilator 5.020에서 게시 대상 소스를 그대로 사용해
`bash scripts/verify.sh`를 실행했다. 실행 스크립트 종료 코드는 0이다.

| 검사 | 결과 |
|---|---|
| 기본 구성 lint | PASS |
| Decode 2/4, 분기 결과 2, Window 5 구성 lint | 2 PASS |
| 실행 중 리셋 3회 | PASS |
| 기본 무작위 seed 91, 6101, 721, 20261106 | 4 PASS |
| 긴 무작위 seed 70103, 25,002개 Commit | PASS |
| 예외·부작용·복수 Window·분기/예외/인터럽트 경합 시나리오 | 4 PASS |
| 체크포인트 용량·프로그램 순서·복원·포인터 순환 | PASS |
| 커스텀 분기 예측기 | PASS |
| PC 순환·5개 Window 나이 비교·부작용 승인/완료 | PASS |

합계는 **lint 3개, 시뮬레이션 13개 PASS**다. 기본 통합 시험에서 최대
Decode/Issue/Commit 3/5/3, 체크포인트 4개 사용 및 포화 대기, Issue/Result/LSQ
폐기를 관측했다. 참조 모델과 assertion을 사용하는 Mock Backend 시험이다.
결과 원문과 SHA-256은 [validation/results.json](validation/results.json)에 있다.

`scripts/xsim.ps1`과 Vivado 구현 스크립트도 포함한다. 이번 게시 준비의 PASS
개수에는 새로 실행하지 않은 XSIM/OOC 결과를 포함하지 않았다.

## 같은 스케줄러를 포함한 별도 전체 SoC 검증

PZ-A7200T-KFB 실보드에서 실행 유닛·CSR·MMU/TLB·DDR·SD·UART 등을 연결한
전체 SoC를 시험했다. 이 저장소의 20개 RTL 소스는 그 보드 빌드의 스케줄러 소스와
바이트 단위로 대조했다. [소스 명세](provenance/scheduler_sources.json)를 참고한다.

| 전체 보드 시험 | 관측 결과 |
|---|---|
| 진단 SD → Linux → BusyBox UART 쉘 | PASS |
| 산술 명령 / 커널 버전 | `42` / `6.12.0-oryukdo-kfb` |
| Linux 가용 메모리 | 1,024,148 KiB |
| 상위 DDR 16페이지 읽기·쓰기 | PASS, `0xbee00000`~`0xbef08ffc` |
| CPU / fabric 클럭 | 50 / 100 MHz |
| 배선 후 Setup WNS / TNS | +0.101 / 0 ns |
| 배선 후 Hold WHS / THS | +0.023 / 0 ns |
| 전체 SoC LUT / FF / BRAM / DSP | 108,798 / 72,969 / 101.5 / 62 |
| 배선 오류 / CDC Warning·Critical | 0 / 0 |
| 남은 DRC Warning | 생성된 MIG 내부 BUFC-1 ×4, REQP-1709 ×1 |

이는 **전체 SoC**의 결과이며 스케줄러 단독 자원·타이밍 수치가 아니다.
실보드의 Linux 정지는 타이머 처리 중 반복되는 페이지 테이블 접근과 관련됐고,
스케줄러 외부의 명령·데이터 TLB를 추가한 뒤 해소됐다. 해당 TLB 소스와
보드 비트스트림은 이 저장소에 포함하지 않았다.

실보드 검증은 trace-v2 진단 커널과 JTAG 재구성 후 SD 부팅을 사용했다.
RAM/CPU 스냅샷을 주입한 시험은 아니다. 진단 출력은 실행 시간에 영향을 준다.
메모리 전체 전수 검사, HDMI 영상의 시각적 출력, 진단 표시 없는 원래 SD의
실보드 재시험을 완료했다는 뜻은 아니다.

## 아직 구분해서 남기는 항목

- 전체 SoC의 SD부터 시작하는 장시간 RTL 콜드 부팅은 별도로 진행 중이다.
- DDR 지연 30 조건의 스냅샷 후속 시험은 2억 사이클 한도 내 쉘에 도달하지 못했다.
  시계 전환과 타이머 394회 복귀는 확인했지만 쉘 PASS로 세지 않는다.
- 현재 게시 소스의 스케줄러 단독 OOC 배선을 새로 측정한 수치는 제공하지 않는다.
- Linux 부팅 성공은 모든 명령·예외·메모리 경합의 완전한 검증을 의미하지 않는다.
