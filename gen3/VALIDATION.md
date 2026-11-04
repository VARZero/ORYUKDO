# Gen3 검증 기록

2026-11-04, Verilator 5.020의 `--binary --timing --assert`, C++ 실행 모델로 검사했다.
`-Werror-LATCH`를 적용했다. 보고서의 `source_hashes`는 검사한 RTL/TB 내용의 SHA-256이며,
경로는 `gen3/` 기준이다. 컴파일 성공뿐 아니라 실제 lane handshake와 최종 상태를 검사했다.

| 구성 | 결과 | 보고서 |
|---|---:|---|
| 기존 기능 회귀: 기본 predictor / 기본 LSQ | 29/29 | [default.json](validation/default.json) |
| 기존 기능 회귀: 3 windows × 3 slots, ARCH 8 / PHY 11 / LSQ 3 | 29/29 | [small.json](validation/small.json) |
| 등록된 BTB predictor / LSQ ABI 2 wrapper | 29/29 | [custom.json](validation/custom.json) |
| 등록된 0-cycle combinational predictor | 29/29 | [combinational.json](validation/combinational.json) |
| 아래 10개 폭·자원 구성, 각각 13개 사례 | 130/130 | [widths.json](validation/widths.json) |
| 커스텀 predictor / LSQ, 4d7i | 13/13 | [width-custom.json](validation/width-custom.json) |
| 등록 도구 단위검사 | 3/3 | `python3 gen3/tools/test_components.py` |
| 원본 EULSUKDO 회귀: scheduler flow/stress, LSQ, banked RS | 4/4 | [baseline.json](validation/baseline.json), 원본 복사 시 실행 기록 |

총 현재 Gen3 SV 실행 259개와 Python 검사 3개가 통과했다.
기본 최상위 2-decode / 5-issue, 8 windows × 16 slots의 lint/elaboration도 통과했다.
Gen3 최상위에서 latch나 조합 루프 경고는 발생하지 않았다. 기존 모듈에서 이어진
정수/벡터 폭 변환 경고는 남아 있다. Rename 후보 인덱스의 폭 변환은 명시적으로 처리했다.
IST 차등 검사의 원본 참조 인스턴스에서는 기존 `available_tree`의 `UNOPTFLAT` 경고가 발생한다.
Gen3 IST에서는 같은 트리를 단일 조합 블록으로 기술해 이 배열 단위 경고를 제거했다.
초기 단일 입력 구현의 검증 기록은 Git 이력에 보존되어 있다.

## 폭과 확장성

`d`는 decode 수용 lane, `i`는 구성된 EX issue 포트 수다.
EX 모든 포트가 매 사이클 채워진다는 의미는 아니다. 아래 피크는 실행한 13개 사례에서 관찰한
동시 수용/처리 수이며, 평균 IPC나 FPGA 합성 결과가 아니다.

| 구성 | Decode / IST 투입 피크 | AGU / LSQ 완료 피크 | outstanding 피크 | 특이 조건 |
|---|---:|---:|---:|---|
| 1d3i | 1 / 1 | 1 / 1 | 1 | 최소 폭 호환 |
| 2d5i | 2 / 2 | 1 / 1 | 4 | 기본 폭 |
| 3d5i | 3 / 3 | 1 / 1 | 4 | front-end 확장 |
| 3d6i | 3 / 3 | 2 / 2 | 4 | 다중 AGU·완료 |
| 4d7i | 4 / 4 | 2 / 2 | 6 | ID 기반 비순서 응답 |
| full_capacity | 3 / 3 | 2 / 2 | 4 | FDU 8개 × 16 slots, PHY 64, IST 128 |
| independent | 4 / 2 | 2 / 1 | 3 | Decode 4, dispatch 2, 반환 1, EX 결과 3, AGU 포트 3 |
| single_window | 3 / 3 | 1 / 1 | 2 | FDU 1개, window size 5 |
| tiny_windows | 3 / 3 | 2 / 1 | 3 | Decode 4지만 FDU 3개 × 1 slot으로 수용 제한 |
| pressure | 4 / 4 | 2 / 2 | 3 | PHY 19, LSQ 3, IST 17, ISSUE 3, UPDATES 2 |

`tb_gen3_width`는 독립적인 순차 실행 참조 모델과 전체 GPR/메모리 최종 상태를 비교한다.
같은 묶음의 RAW/WAW, 여러 윈도우를 가로지르는 수용, 분기 실패·잘못된 경로 예외,
정상 prefix Store 확정, 여러 outstanding Load, Store 전달, CSR/MMIO, 늦은 취소 응답,
복구 중 older 분기 도착, 묶음 중간 EX/decode 예외와 Rename 복원을 검사한다.
충분한 자원이 있는 구성에서는 실제 다중 lane 수용·IST 투입 및 반복 full-width 수용을 assert한다.
다중 AGU/완료 구성과 outstanding 수 역시 동시 처리가 발생했는지 assert한다.
`independent`의 AGU 포트는 3개지만 EX 메모리 경로는 2개이므로 관찰 피크는 2다.

## FDU 사건 중재 추가 회귀

폭별 벤치 `tb_gen3_width`의 다음 세 사례를 10개 구성 및 커스텀 4d7i에서 실행한다.
단순 최종 상태 비교에 더해 해당 동시 사건이 실제로 발생했는지 coverage assertion으로 확인한다.

| TEST | 확인한 상황 |
|---:|---|
| 10 | 두 EX 예외의 결과 포트 순서를 뒤집어도 오래된 위치·cause·tval 선택. 자원이 충분한 구성에서는 같은 FDU 안의 사건 |
| 11 | younger 사건의 RESTART 사이클에 도착한 older EX 예외를 잃지 않고 Trap 전달. 다중 FDU는 분기 실패, 단일 FDU는 같은 윈도우의 younger EX 예외로 복구 시작 |
| 12 | 오래된 분기가 마지막 FDU 번호, younger 예외가 FDU 0일 때 동시에 보고해도 Head 기준 순서 유지. 단일 FDU 구성에서는 분기 뒤 wrong-path 실행 억제 |

중재 트리는 `WINDOWS` 후보만 받으며, 슬롯 전체 나이 비교와 슬롯 × 결과 포트의 학습 검색을
제거했다. 8 FDU의 윈도우 간 중재는 3개의 비교·선택 층이다. 합성 후 LUT 깊이·면적·클럭은
측정하지 않았다. 정상 Dispatch의 전체 슬롯 검색은 아래 FIFO 변경으로 제거했으며,
LSQ 선택 경로는 아래 트리 변경을 적용했다. 전체 항목 쌍의 비교 자체는 남는다.

## Dispatch FIFO 추가 회귀

`tb_gen3_dispatch`를 각 통합 회귀에 추가했다. FCL 외부 포트만 직접 구동하며,
내부 신호 force나 ready 덮어쓰기는 사용하지 않는다.

- lane별 ready `101`, `110`, `011`에서 수용 prefix만 전진하고 뒤 lane이 추월하지 않는지 확인한다.
- 앞선 세 명령이 backend에 들어갔지만 EX를 시작하지 않은 상태에서 뒤 분기만 실행한다.
- 분기 실패 시 FIFO의 wrong-path 대기 8개가 제거되는지 확인한다.
- 기존 Undo 순회에서 앞선 세 명령을 다시 구성하고 정확한 PC 순서로 공급하는지 확인한다.
- 복구로 포인터가 순환한 뒤 새 명령을 정상적으로 이어 붙이는지 확인한다.

기존 폭 회귀는 정상 FIFO 순환, 동시 enqueue/dequeue, 비거듭제곱 용량,
Decode/Dispatch 폭 차이, 용량보다 큰 lane 수, 반복 복구 및 다중 투입을 함께 검사한다.
슬롯 ID 저장 배열은 추가되지만 packet은 복제하지 않는다. ID와 packet의 동적 읽기 MUX,
PHY ready 조회 및 lane prefix 경로는 남아 있어 실제 타이밍 개선량은 미측정이다.

## LSQ 선택 트리 추가 회귀

`tb_gen3_lsq_select`는 변경 전 순차 검색 알고리즘을 참조 모델로 유지하고,
새 조합 선택 모듈의 전체 전달 데이터·바이트 마스크·Load 적격 비트·전체 전달 비트·
외부 요청 항목을 입력마다 대조한다. 내부 상태 force나 DUT 함수 재사용은 없다.

- 기본 구성: DEPTH 32 / DATA 32 / ADDR 8, 6,224개 입력 상태.
- 소형 구성: DEPTH 3 / DATA 64 / ADDR 8, 6,021개 입력 상태.
- 모든 Head 위치에서 여러 Store가 같은 바이트를 갱신할 때 가장 가까운 이전 Store를 선택한다.
- 부분 바이트 전달, 미확정 주소, fault/nonspec, 취소, 주소 덧셈의 wrap을 직접 검사한다.
- 각 구성에서 고정 seed의 무작위 상태 6,000개를 추가한다. 확정, 버스 소유, 완료/대기,
  마스크와 주소 겹침을 조합하며, 물리 상태로 동시에 나타나지 않는 조합도 포함한다.
- 기본/커스텀/조합 predictor 회귀는 32항목 구성을, 소형 회귀는 3항목 구성을 실행한다.
  이 조합 검사는 새 SV 실행 4개에 포함된다. 무작위 상태 수를 SV 실행 수에 더하지 않는다.

기존 통합·폭 회귀도 모두 재실행하여 ABI 2, 다중 예약/AGU/완료, ID 비순서 응답,
외부 backpressure, 윈도우 간 전달, 늦은 취소 응답과 확정 Store 보관을 확인했다.
선택 트리는 같은 사이클의 기능을 유지하며 새 파이프라인 단계가 없다.
합성 후 타이밍 동등성이나 성능 향상을 입증한 결과는 아니며, FPGA 합성·배치·배선은 미실행이다.

## Rename 병렬 할당·전달 추가 회귀

`tb_gen3_rename`는 변경 전 순차 할당·map 갱신 알고리즘을 독립 참조 모델로 사용한다.
매 사이클 Available/New/Old/RS1/RS2와 Ready, 실제 map/free 상태를 비교한다.
참조 모델은 DUT의 후보 트리나 함수에 의존하지 않으며, 이력을 별도로 보관해
정상 반환과 역순 Undo를 구동한다. 내부 상태 force는 없다.

- 기본: ARCH 16 / PHY 64 / LANES 4 / RETURNS 3 / RESULTS 3.
- 소형: ARCH 4 / PHY 5 / LANES 7 / RETURNS 2 / RESULTS 2.
  PHY와 lane 수가 모두 2의 거듭제곱이 아니며 lane 수가 PHY 수보다 많다.
- 같은 논리 레지스터를 전 lane이 읽고 쓰는 묶음, 전체 PHY 소진과 부분 수용,
  정상 반환 후 ID 재사용, 반복 역순 복구를 직접 검사한다.
- 고정 seed의 3,000사이클을 더해 invalid/non-writer/x0, RAW/WAW,
  부분 admission, 완료, 동시 반환·할당 및 Undo를 조합한다.
- 같은 PHY의 완료와 할당이 겹칠 때 할당이 Ready를 지우는 우선순위도 확인한다.
- 실제 최대 동시 writer 할당, 부족 상태, 반환·재사용·Undo 및 RAW/WAW 발생을 assert한다.
  충분한 자원의 4-lane은 4개, PHY 5개인 7-lane은 P0를 제외한 4개를 동시에 제공한다.

이 벤치는 통합 회귀 구성마다 1회씩 총 4개의 SV 실행으로 집계한다.
기존 폭 회귀에서 1/2/3/4-decode, 독립 Dispatch 폭과 분기·예외·인터럽트 복구도 재검사했다.
논리적 단계 구성을 확인한 결과이며 합성된 LUT 단계 수나 Fmax 측정은 아니다.

## Backend 읽기·선택·희소 Undo 추가 회귀

| 검사 | 기본 구성 | 소형 구성 | 검증 방식 |
|---|---|---|---|
| `tb_gen3_util` | N=8, banks=3, rows=5 | N=1, banks=1, rows=1 | 모든 valid 마스크/Head의 순위·개수·masked OR, 모든 표현 가능한 읽기 주소 대조 |
| `tb_gen3_rs` | write 8 / read 3 / entries 128 | write 5 / read 7 / entries 17 | 기존 RS queue와 매 사이클 ready/valid/유효 payload 일치 + 독립 수신 scoreboard |
| `tb_gen3_ist` | decode 3 / entries 128 / issue 5 / banks 8 | decode 2 / entries 3 / issue 3 / banks 8 | 기존 IST와 매 사이클 수용·issue·wait 출력 일치 + 원본 scoreboard/격리 검사 |
| `tb_gen3_prm` | decode 4 / updates 5 / depth 3 | decode 2 / updates 2 / depth 2 | 순차 dedup/prefix 참조 대조, 완료 알림의 exactly-once, 막힌 head·reset 검사 |

위 네 벤치는 통합 회귀 네 구성마다 실행하여 16개 SV 실행을 추가한다.
PRM 입력은 현재 Gen3의 수용 신호를 따른다. 원본 벤치의 연속 8사이클 무조건 투입 가정은
기존 Gen3 plan 단계와 맞지 않아 변경 전·후에서 동일하게 실패했다. 이 입력 구동을 수정한
벤치는 양쪽에서 통과했다. RTL을 바꾸어 검사를 우회하지 않았으며, 해당 TB만 변경된
기본/소형/커스텀 보고서는 PRM을 재실행한 기록을 `targeted_reruns`에 남긴다.
plan 단계의 기존 backpressure는 유지되므로 무조건 매 사이클 묶음을 수용한다는 의미는 아니다.
RS·IST의 선택 방식만 바꾼 구간은 기존 구현과 사이클 단위로 비교한다.
비교 대상인 EULSUKDO 원본 RTL은 수정하지 않는다.

- `tb_gen3_dispatch`: Undo가 실제 할당된 12슬롯만 방문하고, 16슬롯의 빈 부분을
  건너뛰는지 assert한다. replay의 프로그램 순서도 함께 확인한다.
- `tb_gen3_lsq_multi`: 같은 token을 두 AGU 포트에 동시에 보낼 때 앞 포트만 수용한다.
  확정 Store의 응답을 보류한 상태에서 같은 slot의 새 generation Load를 예약하고,
  이전 generation AGU를 거부하면서 새 AGU를 수용하는지 검사한다.
  새 Load 완료·취소 이후에도 이전 확정 Store 기록은 응답까지 유지한다.
- 기존 동시 분기/예외, 같은 사이클 younger 결과 차단, 늦은 AGU/cancel,
  복구 중 older 사건 및 RESTART 사건 사례를 새 메타데이터 읽기 경로에서 재실행한다.
- 최종 보고서의 SHA-256은 Gen3 IST/RS/util과 해당 테스트벤치까지 포함한다.

AGU 직접 조회표는 상태 비트를 추가하는 변경이며 면적 감소를 검증한 것이 아니다.
FCL read bank는 좁은 필드의 조합 선택 구조를 나타내며 실제 RAM 추론은 확인하지 않았다.
Undo 방문 수 이외의 클럭/Fmax·LUT·배선 지연 개선량은 합성 후 측정해야 한다.

## 통합 사례

| TEST | 확인한 상황 |
|---:|---|
| 0 | RAW/WAW 의존성, no-RD 명령, GPR 결과 유지 |
| 1 | 분기 실패, 링크 결과 보존, 잘못된 Store 억제, 늦은 AGU, 복구 후 실행 |
| 2 | 윈도우 내부 예외와 정상 prefix Store 확정 |
| 3 | 먼저 알려진 younger 예외를 older 분기 실패가 취소 |
| 4 | 인터럽트 경계 취소와 GPR 복원 |
| 5 | 같은 윈도우의 Store 뒤 nonspec Load 직렬화 |
| 6 | FDU 확정 후 남은 Store의 지연 응답 및 시스템 오류 전달 |
| 7 | CSR 결과를 기다리는 후속 Rename/operand 의존성 |
| 8 | 같은 사이클 older 분기 실패와 younger 예외 |
| 9 | 외부 반영 전 Store→Load 전달 |
| 10 | 반복 WAW/RAW, FDU 순환과 PHY 재사용, 자원 압력 |
| 11 | younger 분기 복구 도중 더 오래된 분기 실패 도착 |
| 12 | 윈도우 첫 명령 예외, 빈 prefix, Trap 이후 실행 |
| 13 | decode 예외의 PC/cause/tval 및 EX issue 억제 |
| 14 | EX cancel acknowledgment를 사용하는 분기 복구 |
| 15 | 같은 사이클의 분기 실패와 younger 일반 결과 |
| 16 | 분기 복구 중 이미 확정한 Store 기록 유지 |
| 17 | 실제 CSR 실행 오류와 후속 상태 복원 |
| 18 | AGU/MMU Store fault, 외부 쓰기 억제, 물리 주소와 별도의 tval |

`tb_gen3_lsq`는 추가로 서로 다른 byte 주소의 부분 Store 중첩, unknown-address 대기,
completion backpressure, 확정 Store가 남아 있는 slot 재사용, stalled request 취소,
늦은 응답 회수와 오류 보관을 확인한다.
`tb_gen3_lsq_multi`는 3-lane 예약, 2-lane AGU/완료, 3개 outstanding 및
ID 역순 응답을 검사한다. completion backpressure, 바이트별 전달, 여러 확정 Store,
취소 응답 drain, 미확정 주소 대기, 독립 Load 중첩과 같은 주소 읽기 순서를 포함한다.
`tb_gen3_predictor`는 epoch 전달, flush, 응답 backpressure, 같은 사이클 응답을 검사한다.

기반 소스 비교 결과 EULSUKDO Gen2의 40개 RTL/TB/도구 파일은 그대로 복사되어 있다.
추가한 Gen3 파일과 빌드 산출물 제외 규칙은 별도다.

## 검증 범위의 한계

외부 EX/PRF/메모리는 테스트벤치 모델이다. ISA 전체, 실제 MMU와 CSR의 privilege 규칙,
메모리 일관성·coherence, AMO/LR/SC, 버스 프로토콜 변환, 운영체제 부팅은 검증하지 않았다.
LSQ 선택기와 Rename의 무작위 참조 대조는 코어 전체의 무작위/형식 검증이나
FPGA 합성·배치·배선 결과를 대체하지 않는다.
전체 backend 대기 상태 초기화 후 replay, 공유 Undo 순회, 메타데이터 선택망의
복구 지연·면적·타이밍은 후속 측정 대상이다. 메모리 외부 요청/응답은 각각 1채널이다.
여러 outstanding을 지원하지만 다중 물리 버스 포트나 주소 의존성 추측/replay는 구현하지 않는다.
파라미터로 폭을 확장할 수 있어도 임의의 모든 조합을 검증했다는 뜻은 아니다.
표에 명시한 구성 이외에는 동일 회귀와 실제 EX/PRF/버스 연결 검증을 추가해야 한다.
