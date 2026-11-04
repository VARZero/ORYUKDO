# ORYUKDO Gen3 — Flow Window 기반 실행·복구

EULSUKDO Gen2 `9b0e1c6b792b132f05844c3113ff8dfde712cd77`의 `gen2/`를
이 디렉토리에 복사한 뒤, 별도의 Gen3 최상위와 제어부를 추가했다.
ORYUKDO Gen2의 `frontier`를 이름만 바꾸거나 FDU를 명령어별 ROB로 바꾸지 않는다.
기존 `gen2/`는 변경하지 않는다. 2026-11-04 수정에서 다중 Decode/Rename/IST 투입과 확장 가능한 LSQ를 복원했다.
FPGA 자원·타이밍, 실제 MMU/CSR/EX 통합, 보드 실행은 아직 측정하지 않았다.

## 구성과 변경점

| 부분 | 현재 구현 | 구현상의 주석 |
|---|---|---|
| 최상위 | `src/RTL/oryukdo_gen3_scheduler.sv` | 디코드 입력, 외부 EX/PRF, 메모리 서비스, Trap 출력 연결 |
| FCL/FDU | `oryukdo_gen3_fcl.sv` | FDU는 Flow Window 단위. 명령별 완료 비트와 Rename 이력을 갖고 공유 제어기로 확정·복구 |
| NEL/Rename | `oryukdo_gen3_rename.sv` | 다중 PHY 할당, 묶음 내부 RAW/WAW 전달, writer별 Undo 이력. FCL의 역순 Undo로 매핑 복원 |
| IST/RS | `oryukdo_gen3_instruction_state_table.sv` / `oryukdo_gen3_ready_station.sv` | Gen2 bank 저장·prefetch·출력 레지스터를 유지하고 선택망을 변경. PC 필드에 `{token, PC}` 전달 |
| PRM | `oryukdo_gen3_dependency_mapper.sv` | 기존 파이프라인 의존성 엔진 재사용. PHY 할당은 복구 가능한 Rename 쪽으로 이동하고 ready 상태를 공유 |
| WBC | FCL의 공통 결과 접수·유효성 판정 | 취소 결과의 PRF 쓰기, ready, 완료, 분기 갱신 모두 차단. 외부 PRF는 `o_wb_*`만 사용 |
| 분기예측기 | 기본 fall-through, 교체 모듈 등록 지원 | Gen2의 PC/epoch 식별을 유지하고 request/response ready를 추가 |
| LSQ | `oryukdo_gen3_lsq.sv`, ABI v2 교체 모듈 등록 | 예약·AGU·완료 폭과 outstanding 수 독립 설정. 확정된 Store 기록은 FDU와 별도 수명 |

원본 EULSUKDO의 `eulsukdo_scheduler`, `flow_control_logic`, `new_entry_logic`,
`physical_register_mapper`, `load_store_queue`, `write_back_concatenation`도
비교·기존 회귀용으로 복사되어 있다. **Gen3에서 실제 사용되는 파일은 `files.f`로 선택**한다.
PRM의 외부 할당 분리 형태는 ORYUKDO Gen2 `84e07b6`의 dependency mapper를 기반으로 한다.

## 완료, 확정, 복구

- **완료:** 연산 결과가 새 PHY 또는 내부 메모리 기록에 준비됨. Store는 AGU/MMU 검사와
  주소·데이터 저장 후 완료하며, 외부 버스 응답을 기다려 EX 완료를 다시 보내지 않는다.
- **확정:** 오래된 윈도우부터 정상 완료한 범위를 확정한다. 정상 경로는 윈도우 전체에
  `o_window_confirm`을 한 번 발생시킨다. GPR 값을 ARF로 옮기는 작업은 없다.
  Old PHY 반환은 확정 이후 공유 순회기로 수행한다.
- **분기 실패:** 결과를 받는 즉시 잘못된 경로를 표시하고 redirect한다. 분기 자신과
  JAL/JALR 링크 결과는 보존한다. 오래된 윈도우의 자원 반환 중에도 redirect를 지연하지 않는다.
- **예외:** 런타임 예외 위치부터 취소하고 유효 윈도우 끝을 그 앞까지 줄인다.
  오래된 명령과 예외 전 prefix가 완료·확정되면 PC/cause/tval과 Trap을 출력한다.
- **동시 사건:** 프로그램 순서가 우선이다. 복구 중 더 오래된 분기/예외가 도착하면
  취소 범위를 확대한다. 오래된 분기 실패로 버려진 예외는 Trap으로 전달하지 않는다.
- **인터럽트:** 이미 확정한 경계 뒤의 취소 가능한 명령을 제거한다. 모든 명령의 정상
  완료를 기다릴 필요가 없다. 이미 실행 허가한 CSR/MMIO가 있는 윈도우는 그 경계를
  마칠 때까지 유지한다. 취소 대상 EX가 취소 응답을 못 하면 자연 완료까지 정리는 기다린다.
- **취소와 재사용:** RS/IST/PRM을 리셋하여 대기 상태를 비운다. 오래된 실행 중 명령은
  보존한다. 취소 대상 EX의 terminal result 또는 cancel acknowledgment와 LSQ drain을
  확인한 후 역순 Undo를 수행한다. 이후 살아남은 미실행 명령만 IST에 다시 넣는다.
  FDU/PHY 재사용은 정리보다 먼저 진행되지 않는다.

분기·예외 중재는 명령 배열 전체 검색 대신 **FDU별 사건 기록**을 사용한다.
결과 토큰의 `flat_slot`에서 `window = flat_slot / WINDOW_SIZE`,
`offset = flat_slot % WINDOW_SIZE`를 구하고, 해당 FDU의 기록에 직접 반영한다.
윈도우 크기가 2의 거듭제곱이면 이 분리는 비트 선택이다. 세대 검증과 기존 포트 형식은 유지한다.

- 같은 사이클의 사건은 즉시 후보로 사용한다. FDU 기록에 저장하기 위해 redirect를 한 사이클 미루지 않는다.
- 같은 FDU에서는 기존 사건 위치와 **이번 결과 포트들이 보고한 위치**만 비교한다.
  내부의 모든 명령을 검색하지 않는다. decode 예외도 할당 시 해당 FDU에 기록한다.
- FDU 간에는 Head 기준 순환 나이를 비교하는 균형 트리를 쓴다. 8 FDU이면
  윈도우 간 비교·선택은 3단계다. 전체 회로의 LUT 깊이나 합성 타이밍 수치는 아니다.
- 뒤쪽 FDU는 전체 취소하고, 선택된 FDU 안에서만 절단 offset을 적용한다.
  분기는 윈도우의 마지막 명령이므로 분기 자신까지 보존하며, 예외는 해당 offset부터 취소한다.
- RESTART 사이클에 도착한 살아 있는 명령의 사건은 FDU 기록에 보존해 다음 RUN에서 처리한다.
  선택된 사건을 소비하면 그 사건 및 취소되는 younger 사건 기록은 비운다.
- 분기예측기 학습 대상도 전체 슬롯 × 결과 포트 검색 대신 결과 포트의 FDU 나이로 선택한다.

정상 Dispatch도 전체 슬롯을 검색하지 않는다. 할당 순서대로 **슬롯 번호 FIFO**에 넣고,
앞의 `DISPATCH`개 위치만 읽어 IST에 공급한다. 데이터 packet은 기존 FDU 배열에 유지한다.

- FIFO 깊이는 `WINDOWS × WINDOW_SIZE`, 각 항목은 슬롯 번호 폭이다. 128슬롯이면
  ID 저장 비트는 128 × 7 = 896비트이며 포인터·개수 레지스터가 추가된다. FPGA 자원량 실측은 아니다.
- lane별 backpressure가 다르면 먼저 막힌 lane 뒤는 보류하고, 수용된 prefix만 pop한다.
  `valid`는 자기 lane의 `ready`를 기다리지 않지만 뒤 lane은 앞 lane의 수용 여부를 따른다.
  기본 IST/PRM의 ready는 현재 valid와 독립적인 저장 상태로 결정된다.
- 분기·예외 취소 시 FIFO를 비운다. 기존 역순 Undo 순회에서 살아남은 미실행 명령의
  ID를 FIFO 앞에 넣어 순서를 복원한다. IST에 이미 공급했어도 EX가 시작되지 않은 명령은 포함한다.
  별도 replay 검색이나 추가 순회 사이클은 없다. 더 오래된 사건이 오면 다시 비우고 복구한다.
- 큐 항목을 고르는 전체 슬롯 priority scan은 제거했지만, FIFO ID 읽기 → FDU packet 읽기 →
  PHY ready 조회의 선택 경로는 남는다. `DISPATCH` lane 간 수용 prefix 논리도 존재한다.
  실제 LUT 깊이·클럭 개선은 합성·배치·배선으로 확인해야 한다.

LSQ의 주소 의존성과 전달 선택은 같은 파일의 `oryukdo_gen3_lsq_select` 조합 모듈로 분리했다.
메모리 ABI 2, 상태 레지스터 및 요청/응답 타이밍은 유지한다.

- 물리 항목 번호를 고정해서 연결하고 Head 기준 나이는 항목마다 한 번 계산한다.
  선택을 위해 `q[(head+n)%DEPTH]`로 전체 배열을 회전해서 읽던 경로를 제거했다.
- 바이트 주소를 항목별로 계산하고 주소 일치 신호를 Load 겹침 검사와 Store 전달에 공유한다.
  주소 미확정·nonspec·fault와 겹치는 미완료 Load의 대기 조건은 기존과 같다.
- 각 Load 바이트에는 가장 가까운 이전 Store를 균형 트리로 선택한다. 서로 다른 Store가
  각각의 바이트를 제공할 수 있고 윈도우 경계에서도 전달을 유지한다.
- 외부 요청은 별도의 균형 트리에서 가장 오래된 적격 항목을 선택한다. 전체 전달 Load는
  종전처럼 여러 항목이 동시에 완료 준비를 할 수 있으며, 버스 요청은 기존 1채널이다.
- 32항목일 때 Store 선택 트리와 요청 선택 트리는 각각 5개의 비교·선택 층이다.
  두 경로가 연결될 수 있고 주소 비교·상태 조건·마스크 축약도 있으므로 **전체 LUT 깊이가
  5라는 의미는 아니다**. 새 레지스터 단계나 추가 처리 사이클은 없다.
- 전체 항목 쌍의 주소 비교는 여전히 대략 `DEPTH² × BYTES²` 규모다. 이번 변경은
  선택 깊이와 회전 읽기를 다루며, 비교기 수·FPGA 면적·클럭 개선량은 합성으로 확인해야 한다.
  AGU와 completion 선택은 아래 추가 개선을 적용했다.

Rename은 자유 PHY 선택과 묶음 내 의존성 전달을 분리했다.

- 자유 비트맵에서 가장 작은 PHY 번호를 최대 `DECODE`개 선택하는 공유 균형 트리를 사용한다.
  각 노드는 정렬된 후보 목록과 `DECODE`에서 포화되는 개수를 조합 논리로 합친다.
  앞 lane이 비트맵을 수정한 뒤 다음 lane이 다시 검색하던 연결은 제거했다.
- lane별로 앞선 유효 writer 수를 균형 합산해 후보 목록의 자기 순번을 고른다.
  non-writer, invalid, x0는 PHY를 소비하지 않는다. 자원 부족 시 낮은 번호의 lane부터 제공한다.
- 기존 매핑은 lane마다 병렬로 읽고, 앞선 제공 가능 writer 중 같은 논리 레지스터를 쓰는
  가장 가까운 lane의 새 PHY를 균형 선택 트리로 전달한다. Old PHY와 두 source 모두 적용한다.
- 같은 묶음에서 같은 목적지에 여러 번 쓰더라도 각각 별도의 New/Old PHY 이력을 만든다.
  tentative 출력은 기존처럼 valid/available 기준이며, 실제 매핑 갱신은 `i_allocate`에서만 한다.
- map/free/ready 상태와 완료·할당·반환·Undo의 갱신 우선순위는 유지한다. 새 큐나 레지스터
  단계 없이 기존 수용 사이클과 폭을 유지한다.
- PHY 64개의 후보 합성 트리는 6층, 4-lane의 앞 writer 선택 트리는 최대 2층이다.
  각 층의 개수 합산·후보 MUX 및 map 읽기가 있어 전체 LUT 깊이를 뜻하지 않는다.
  면적과 클럭의 개선량은 합성·배치·배선으로 확인해야 한다.

## Backend 선택 경로 추가 개선

기존 처리 폭, 외부 포트, 레지스터 단계와 oldest-first 동작을 유지하면서 다음 경로를 변경했다.
공유 조합 모듈은 `oryukdo_gen3_util.sv`에 있다.

| 경로 | 적용한 구조 | 남는 비용·주의점 |
|---|---|---|
| FCL 메타데이터 | 결과/RS/AGU/cancel 포트의 상태 읽기를 공유하고, 좁은 상태 필드와 결과 정보·packet 읽기를 분리. 윈도우 내부 row 선택 뒤 윈도우 선택 | 읽기 포트 수와 packet MUX는 남음. 저장 배열의 물리 BRAM 분할을 의미하지 않음 |
| 분기 결과 → WBC 차단 | 윈도우별 younger/선택 비트와 절단 offset을 공유. WBC·AGU·cancel은 전체 슬롯 kill 벡터를 다시 읽지 않고 해당 경계를 직접 검사 | 외부 `o_kill` 비트맵과 배선 부하는 남음. 결과를 받은 같은 사이클의 차단 유지 |
| LSQ AGU | FDU slot → 최신 LSQ entry 표로 후보를 바로 조회하고 전체 generation/token 검증. 같은 token의 중복 AGU는 앞 포트만 수용 | slot당 entry 번호와 valid 비트 추가. 새로운 AGU를 기다리는 동일 slot 기록은 하나여야 함 |
| LSQ 완료 | 물리 항목의 적격 비트를 병렬 prefix로 순위화하고, 빈 완료 포트 순위와 연결. payload는 one-hot OR 트리로 직접 선택 | 순위 계산·선택망은 남음. 출력 레지스터와 backpressure 유지 |
| IST·RS | bank payload를 회전시키지 않고 Head 기준 순위를 계산. one-hot 선택으로 payload/메타데이터를 함께 전달 | 기존 bank 충돌과 공급 제약 유지. 선택 인덱스를 만든 뒤 payload를 재조회하는 단계를 제거 |
| PRM | 묶음 내 같은 IST/PHY 쌍 제거와 PHY별 이전 waiter 개수를 병렬 비교·균형 합산 | 항목 쌍 비교량은 남음. preprocess/map/notify 파이프라인 유지 |
| Undo | 각 윈도우의 실제 사용 끝에서 역순 순회. 앞 윈도우로 갈 때 빈 윈도우와 미사용 꼬리를 건너뜀 | 살아 있는 prefix도 replay 재구성을 위해 방문. writer별 Rename 복구는 계속 순차 처리 |

AGU 조회표는 `SLOTS × (ceil(log2(LSQ_DEPTH)) + 1)`비트의 상태를 추가한다.
128슬롯/LSQ 32이면 768비트이며 FF/LUT 사용량의 측정값은 아니다.
확정 Store가 이전 generation으로 LSQ에 남아 있어도 새 slot 매핑과 독립적으로 전송을 끝낸다.
조회표가 가리키던 LSQ entry가 재사용되어도 full token 검증으로 이전 AGU를 수용하지 않는다.

`oryukdo_gen3_ring_rank`는 물리 prefix와 Head 이전 개수를 이용해 순환 순서를 계산한다.
8-bank prefix에는 3개 합산 단계와 Head 보정이 있고, payload OR 트리에는 3개 단계가 있다.
이 수치는 논리 구조 설명이며 LUT 깊이 또는 전체 경로 지연의 합성 결과가 아니다.
좁은 필드 읽기와 병렬 선택이 면적까지 항상 줄인다고 보장하지 않는다.

Undo 순회 횟수는 복구 시작 시 활성 윈도우의 `used` 합이며, 재시작 사건이 없을 때의 값이다.
검증 사례에서는 16슬롯 중 할당된 12슬롯만 방문한다. 취소 응답 대기, CLEAN/RESTART 등의
제어 사이클은 별도이며, 더 오래된 사건이 도착하면 필요한 범위의 순회를 다시 시작한다.

새 명령을 수용할 자원이 없으면 admission만 멈춘다. 이미 받은 범위는 닫아 완료·확정할 수
있으므로, 다음 명령이나 분기가 들어와야만 기존 윈도우가 진행되는 의존성은 없다.

## 처리 폭과 확장 파라미터

기본값은 **2-decode / 5-issue, EX 경로별 `{1,3,1}`**이다.
Gen3 초기 구현에서 추가했던 `STRUCT_DECODE_NEW_INST(1)` 고정 연결을 제거했다.
`DECODE`는 실제 Rename 및 FDU 기록 폭이며, `DISPATCH`는 실제 IST 투입 폭이다.
같은 묶음의 여러 writer에 각각 다른 PHY를 할당하고, RAW/WAW는 앞 lane의 새 매핑을 전달한다.
자원이 부족하거나 분기/CSR/예외를 만나면 프로그램 순서상 수용 가능한 prefix만 받는다.
윈도우 용량 경계와 `i_decode_end`는 같은 사이클에도 다음 윈도우로 이어서 수용할 수 있다.

| 파라미터 | 기본값 | 의미 |
|---|---:|---|
| `DECODE` | 2 | 디코드 수용·Rename·LSQ 예약 lane 수 |
| `DISPATCH` | `DECODE` | FCL → IST 투입 폭. admission 폭과 별도로 설정 가능 |
| `EX_LANES`, `PATH_LANES` | 5, `{1,3,1}` | EX 발행 포트 및 경로별 포트 배분 |
| `ISSUE` | `EX_LANES` | Gen3 IST 저장 명령의 발행 폭 |
| `EX_RESULTS` | `EX_LANES` | 일반 EX/CSR 결과 입력 폭. EX 발행 폭과 별도로 설정 |
| `UPDATES` | `EX_LANES+1` | Gen3 PRM → IST 알림 폭 |
| `RETURNS` | `DECODE` | 확정 윈도우의 Old PHY 반환 폭 |
| `AGU_LANES` | 1 | 동시 AGU/MMU 준비 결과 입력 수 |
| `MEM_RESULTS` | 1 | 동시 LSQ 완료 출력 수 |
| `MEM_OUTSTANDING` | 4 | 요청을 준비하거나 응답을 기다리는 transaction의 최대 수 |
| `MEM_TAGGED_RESPONSES` | 0 | 0: 요청 순서 응답, 1: ID로 구분한 비순서 응답 |
| `LSQ_DEPTH` | 32 | 미확정 명령 및 전송이 남은 확정 Store의 메모리 기록 용량 |
| `WINDOWS`, `WINDOW_SIZE` | 8, 16 | FDU 수와 윈도우당 명령 수. 단일 FDU·1-slot 윈도우도 지원 |

예: 3d6i에서 `DECODE=3`, `EX_LANES=6`, `PATH_LANES='{1,3,2}`,
`AGU_LANES=2`, `MEM_RESULTS=2`, `MEM_OUTSTANDING=4`로 설정한다.
4d7i는 `DECODE=4`, `EX_LANES=7`, `PATH_LANES='{1,4,2}`로 설정할 수 있다.
외부 PRF의 쓰기 포트 수는 `EX_RESULTS+MEM_RESULTS`에 맞춰야 한다.

`ENTRIES>=DISPATCH`, `sum(PATH_LANES)==EX_LANES`, `PHY>ARCH`가 필요하다.
마지막 조건은 모든 architectural GPR이 서로 다른 PHY를 쓰는 상태에서도 다음 writer가
진행할 최소 여유를 확보한다. 한 묶음 전체를 수용하려면 그 사이클에 충분한 free PHY/FDU/LSQ가
있어야 하며, 부족하면 prefix만 수용한다. outstanding 한도 역시 LSQ 용량과 준비된 명령 수의 영향을 받는다.

확정된 윈도우의 Old PHY를 반환하는 동안에도 다른 윈도우의 admission·dispatch는 계속한다.
GPR마다 별도 architectural commit을 수행하는 구조는 추가하지 않는다.
복구는 대기 큐를 초기화한 후 살아남은 미실행 명령을 `DISPATCH` 폭으로 재공급한다.
기능·동시 전송 폭 검증은 FPGA의 클럭·면적이나 애플리케이션 IPC 보장을 뜻하지 않는다.

## CPU 측 연결

정확한 포트 폭과 패킷은 RTL 선언을 기준으로 한다.

| 인터페이스 | 연결 규칙 |
|---|---|
| Decode | lane별 `i_decode_valid[l] && o_decode_ready[l]`. 낮은 lane부터 연속된 유효 명령을 제시하고, 수용된 prefix를 제거한 뒤 남은 명령을 재제시. bundle epoch는 공통이며 PC는 lane별. 분기 수용 시 후속 lane은 새 Fetch PC에 맞춰 갱신 |
| EX 패킷 | 상위부터 `{rs2_phy, rs1_phy, rd_phy, imm, uop, path, flow, token, pc}` |
| Token | `{generation, flat_slot}`. `flat_slot = window * WINDOW_SIZE + offset`. IST index와는 다른 수명 |
| EX issue | `o_ex_valid && i_ex_ready`. operand 값은 외부 PRF에서 읽음. 하나의 issue에 terminal event는 정확히 하나 |
| 일반/CSR 결과 | `EX_RESULTS`개 lane의 `i_result_valid`에 원래 token, 결과, 실제 next PC, fault/cause/tval. 메모리 명령은 이 경로로 중복 완료시키지 않음 |
| 메모리 AGU | `AGU_LANES`개 lane. 외부 EX/MMU가 검사한 물리 주소, byte mask, 데이터, nonspec 속성, fault/cause 및 **별도 가상주소 tval**을 `i_agu_*`로 전달 |
| EX 취소 | `o_kill[flat_slot]`를 보고 정상 결과로 끝내거나 `i_cancel_valid/token`으로 정리 완료 통지. cancel 이후 해당 token의 응답을 더 보내면 안 됨 |
| PRF 쓰기 | 오직 `o_wb_valid/phy/data/uop`를 사용. 포트 수는 `EX_RESULTS+MEM_RESULTS`. P0는 불변 0. 유효하지 않은 외부 EX 결과를 직접 쓰면 복구가 깨짐 |
| 메모리 버스 | request/response 각각 1채널 ready/valid, 여러 요청을 동시에 outstanding으로 유지. `o_mem_id`/`i_mem_response_id`로 비순서 응답 선택 가능. 취소된 Load도 응답을 끝까지 회수 |
| Trap | `o_trap` pulse에 PC/cause/tval/interrupt를 외부 CSR/privilege 로직이 저장. vector/권한/interrupt eligibility는 외부 입력 |
| Interrupt | `i_interrupt`는 권한·enable 검사를 거친 pending 요청. Trap 시 내부 요청 사본을 소모하므로 실제 source pending/재요청은 외부 interrupt controller가 보존 |
| 늦은 Store 오류 | `o_system_error_valid/address/cause`를 ready까지 유지. 이미 확정된 쓰기이므로 precise rollback 대신 시스템 오류/NMI 경로에 연결 |

외부 PRF와 외부 EX가 ready/valid를 지켜야 한다. 스케줄러는 ISA decode, 실행기, 실제 MMU,
CSR 파일, interrupt privilege controller를 내장한 완성 CPU가 아니다. 입력 reset은 전체 시스템
quiescent reset이며, 아직 돌아오는 bus 응답과 기존 EX를 남긴 채 스케줄러만 reset하면 안 된다.

## 메모리·CSR 순서

- 기본 LSQ는 메모리 명령을 프로그램 순서로 예약한다. Store 주소가 아직 정해지지 않았으면
  뒤 Load를 대기시킨다. 준비된 앞 Store는 외부 반영 전에도 뒤 Load에 전달하며, 여러 Store의
  중첩은 **바이트별 가장 최근의 앞 Store**가 우선한다. 윈도우 경계를 넘어도 같은 규칙이다.
  주소가 확인된 독립 Load들은 앞 Load의 응답을 기다리는 동안 진행할 수 있다.
  앞 메모리 주소가 아직 불명확하거나 읽기 주소가 겹치면 순서를 유지한다.
  주소 의존성을 추측한 뒤 replay하는 기능을 가정하지 않는다.
  완료 출력이 막혀도 다른 transaction의 응답은 각 기록에 보존할 수 있다.
- 주소는 byte 주소, mask bit `b`와 data byte `b`는 `address+b`에 대응한다.
  외부 버스가 aligned-word strobe를 쓰면 메모리 어댑터에서 정렬해야 한다.
- MMIO/PMA 판정은 외부 MMU/메모리 서비스가 `i_agu_nonspec`으로 넘긴다.
  nonspec Load는 앞부분이 안전해진 뒤 허가한다. 앞 Store가 같은 윈도우에 있으면
  안전한 prefix의 Store 전송을 먼저 허가하고, 앞 메모리 기록이 끝난 뒤 읽는다.
  이는 런타임 MMIO 직렬화를 위한 prefix 처리이며, 일반 윈도우의 확정 단위를 바꾸지 않는다.
- CSR은 이 초기 구현에서 **앞과 뒤에 경계를 둬 단독 윈도우**로 만든다.
  앞 윈도우 확정과 확정된 Store 전송 종료 뒤 실제 EX/CSR 요청을 허가한다.
  실제 CSR 결과가 돌아와야 목적 PHY가 ready가 되고, 윈도우 확정 뒤 후속 Rename을 재개한다.
- 버스는 한 사이클에 최대 한 요청·한 응답을 전송하지만, 앞 응답을 기다리지 않고 다음 요청을
  내보낼 수 있다. 요청 payload와 ID는 ready까지 유지한다. `MEM_TAGGED_RESPONSES=0`이면
  응답 ID를 무시하고 요청 순서대로 연결한다. `=1`이면 살아 있는 ID의 응답을 임의 순서로 받는다.
  같은 ID는 응답이 끝나기 전에 재사용하지 않는다.
- Store 요청은 프로그램 순서대로 외부에 전달한다. 외부 버스 어댑터는 **쓰기 가시성도 요청
  순서대로 유지**해야 한다. 여러 AXI ID의 쓰기 재정렬 등을 허용하는 외부 시스템은 어댑터에서
  순서를 보장해야 한다. nonspec 접근은 앞 메모리 처리가 끝날 때까지 직렬화한다.
- 요청 준비 단계의 MMU/권한 오류는 precise exception이다. 확정 후 Store 응답 오류는
  주소/cause를 보존하여 OS/펌웨어의 시스템 오류 처리로 넘기며, 복구 가능성을 보장하지 않는다.
- AMO/LR/SC, FENCE, 특수 캐시 명령의 ISA별 실행은 제공하지 않는다. 필요한 경우 EX/MMU와
  커스텀 LSQ에서 명령 분류·직렬화·원자성을 구현하고 통합 검증해야 한다.

## 커스텀 모듈 등록

`components.json`에서 이름, SV module, 소스 파일, ABI 버전을 등록한다.
기존 GUI generator에는 Gen3를 섞지 않고, Gen3 전용 도구로 빌드 대상을 선택한다.

```sh
python3 gen3/tools/components.py list

python3 gen3/tools/components.py register predictor my_predictor \
  --module my_predictor --source examples/my_predictor.sv
python3 gen3/tools/components.py register lsq my_lsq \
  --module my_lsq --source examples/my_lsq.sv

python3 gen3/tools/components.py filelist \
  --predictor my_predictor --lsq my_lsq \
  --absolute --output gen3/build/custom.f

verilator --lint-only --timing --unroll-count 1024 -Wno-fatal \
  --top-module oryukdo_gen3_scheduler -f gen3/build/custom.f
```

소스는 `gen3/` 내부에 두고, 의존 파일은 `--source`를 반복해서 등록한다.
기존 등록을 바꿀 때는 `--replace`가 필요하다. 등록 도구는 경로·이름·ABI·module 존재를
검사한다. **포트 호환성은 elaboration, 동작 호환성은 회귀 검사로 확인**한다.
`files.f`의 상대 경로 기본형은 `gen3/`에서 사용한다. 다른 디렉토리에서는 `--absolute`를 쓴다.

- [`examples/custom_predictor/example_gen3_predictor.sv`](examples/custom_predictor/example_gen3_predictor.sv):
  16-entry last-target BTB 예제. 기본 예측기와 동일한 parameter/port 목록.
  등록된 응답은 ready까지 유지하고 flush로 폐기한다. PC/epoch를 그대로 반환한다.
  training은 유효한 분기 결과로만 수행하며, 동시 분기는 가장 오래된 것 하나를 학습한다.
- `predictor/combinational`: 같은 사이클의 request/response도 지원하는 조합형 예제.
  요청자가 응답 수락 전까지 요청 payload를 유지하는 형태다.
- [`examples/custom_lsq/example_gen3_lsq.sv`](examples/custom_lsq/example_gen3_lsq.sv):
  새 LSQ ABI v2를 그대로 보이는 reference wrapper. 내부를 교체할 출발점이며
  별도의 최적화된 LSQ 구현이라고 주장하지 않는다.

Predictor는 ABI 1, LSQ는 **ABI 2**를 사용한다. 기존 ABI 1 LSQ 등록은 선택 단계에서 거부한다.
LSQ를 교체할 때 `ALLOC_LANES`, `AGU_LANES`, `COMPLETE_LANES`, `OUTSTANDING`,
`TAGGED_RESPONSES` 파라미터 및 벡터 포트, request/response ID를 구현해야 한다.
`i_reserve`는 앞단이 수용하려는 메모리 lane이며 `i_allocate`는 실제 수용한 lane이다.
예약 가능 폭은 prospective reserve에 대해 계산하여 ready와 allocate의 조합 루프를 피한다.

LSQ 교체 시 다음 규칙을 유지한다.

1. 예약은 디코드 순서, 완료는 원래 full token을 반환한다.
2. Store 완료는 내부 준비 완료이며 `i_confirm` 전에 외부 Store를 내보내지 않는다.
3. `i_kill`은 미확정 항목에만 적용한다. 같은 slot을 재사용해도 이전 **확정된** 쓰기를 삭제하지 않는다.
4. kill drain은 해당 버스 응답과 대기 completion까지 모두 정리된 뒤 알린다.
5. 확인된 출력 기록은 응답 종료까지 보존한다. 오류 출력은 ready까지 유지한다.
6. `o_serial_valid/token`은 등록된 메모리 분류에서 만들며 `i_kill/i_safe`에 조합 의존하지 않는다.
   FCL의 interrupt 판정과 조합 루프를 만들면 안 된다.
7. 주소·데이터 전달, 메모리 순서, nonspec 접근의 부작용 억제는 커스텀 LSQ도 지켜야 한다.

## 빌드·검사

Verilator 5 이상, Python 3.10 이상, C++ compiler와 make가 필요하다.

```sh
python3 gen3/tools/test_components.py
python3 gen3/tools/run_tests.py
python3 gen3/tools/run_width_tests.py --jobs 2
python3 gen3/tools/run_width_tests.py --configuration 4d7i --predictor example --lsq example --output gen3/build/width-custom
python3 gen3/tools/run_tests.py --small --output gen3/build/small
python3 gen3/tools/run_tests.py --predictor example --lsq example --output gen3/build/custom
python3 gen3/tools/run_tests.py --predictor combinational --output gen3/build/combinational
```

`--verilator /path/to/verilator` 또는 `VERILATOR` 환경변수로 실행 파일을 지정한다.
`run_tests.py --case N`은 기존 통합 사례 하나를, `run_width_tests.py --configuration 3d6i --case N`은 해당 폭의 확장 사례 하나를 실행한다. 로그와 소스 SHA-256은 각 출력 디렉토리에 남긴다.
검사 항목과 실행 결과는 [`VALIDATION.md`](VALIDATION.md)에 정리한다.

기존 EULSUKDO 회귀는 복사된 `src/TB/run_prm_pipeline.py`, `run_lsq.py` 등으로 실행할 수 있다.
Gen3의 동작 검사는 기존 회귀와 별개이며, 기존 FPGA timing 수치는 Gen3 측정값이 아니다.
