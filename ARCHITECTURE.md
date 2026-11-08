# ORYUKDO Gen3 스케줄러

## 리셋과 외부 전송

최상위 `reset_n`은 active-low다. 기본값 `ASYNC_PORT_ISOLATION=1`은 독립 스케줄러 경계용이다. CPU 내부처럼 출력이 BRAM 제어 경로로 되먹임되는 통합에서는 `ASYNC_PORT_ISOLATION=0`으로 두어 `io_live`를 동기 내부 리셋으로 제어한다. 아래의 즉시 외부 차단 설명은 기본값에 해당한다. 입력을 내리면 비동기 clear가 있는 4단 체인에서 외부 valid·accept·commit·trap·부작용 승인을 즉시 차단한다. 내부에는 2단 동기 샘플러를 거친 리셋만 분배한다. 스케줄러 상태, FIFO 포인터와 유효 비트는 상승 에지에서 초기화하고 BRAM 데이터 배열은 유지한다. 초기화 후 기존 내용은 유효 엔트리로 읽히지 않는다. release 체인과 내부 샘플러는 클럭이 동작할 때 진행한다. 정상 해제 후 네 번째 상승 에지부터 인터페이스가 열리며 첫 전송은 이후 상승 에지에서 수락할 수 있다.

IM·EX·분기 예측기·메모리 응답 경로는 같은 시스템 리셋 경계에서 이전 요청과 응답을 정리해야 한다. 이미 승인된 외부 쓰기나 MMIO 부작용은 리셋으로 되돌아가지 않는다. 외부 장치가 독립적으로 계속 동작한다면 이전 응답을 새 부팅 세대로 넘기지 않도록 SoC 브리지가 배출해야 한다.

## 빌드 경계와 원본

작업 디렉터리의 `rtl/sources_gen3.f`가 합성·검증 대상 전체를 정의한다. 디렉터리 이름이 `gen2/src/RTL`인 경로도 이 작업본 안의 복사본이다. 디코더, ALU/PRF 데이터 램, 분기 실행기, PMA/MMU, 외부 메모리 및 특권 CSR은 스케줄러의 포트 밖에 있다. 테스트벤치는 이 경계에서 IM 응답, EX 실행, 물리 레지스터값, RAM, CSR, 읽으면 증가하는 MMIO 카운터를 모델링한다.

입력 ZIP에는 파일 80개가 있다. 원본 Gen2 41개, Gen3 RTL·목록 22개, 검사용 파일 10개, 문서 6개와 README 1개다. 작업 시작 후 원래 추출 디렉터리의 80개 파일을 ZIP 엔트리와 바이트 단위로 대조했다. ZIP SHA-256은 `05f24db3a35571349fc151f550357efa452151524c476aed6bb05c9a7649aeea`이다.

| Gen2 블록 | Gen3 실행 경로 |
|---|---|
| scheduler | `oryukdo_gen3_scheduler`가 FCL, NEL, IST, PRM, RS, LSQ와 WBC를 연결한다. |
| new_entry_logic | Gen3 NEL로 분리했다. 번들 내 소스 전달, WAW 체인과 PHY 준비 테이블을 유지하고 체크포인트·복원 포트를 추가했다. |
| flow_control_logic / FDU | FCL이 원형 Window 할당과 Fetch를 관리한다. 각 FDU가 슬롯별 Rename, 완료, 폐기, 부작용 준비와 반환 정보를 보유한다. |
| instruction_state_table / ready_station | Gen2의 뱅크 기반 IST와 경로별 RS에서 준비된 독립 명령을 Issue한다. |
| physical_register_mapper | Gen2 PHY 할당기, 미준비 피연산자 등록, 통지·반환 큐를 사용한다. 정상 완료, EX 예외와 Guard 폐기는 의존성 해제에 반영한다. |
| load_store_queue / WBC | Gen3 LSQ가 Order FIFO와 Ready FIFO의 태그를 대조한다. WBC 입력 Guard는 오경로 결과를 차단한다. |

입력에 함께 있던 `oryukdo_scheduler_guarded.sv`는 이전 Guard 조립용 top이다. 별도 `checkpoint_bank`, `fdu_accounting`, `exception_rename_replay`, `age_compare`, `lsq_squash_guard`도 정식 top의 실행 인스턴스가 아니었다. 빌드 복사본은 정식 목록의 블록만 담는다. Gen2 FCL과 Gen3 FCL 소스를 한꺼번에 읽으면 내부 `flow_detect_unit` 모듈 이름이 겹친다. 실제 빌드는 Gen3 FCL 하나를 읽는다.

기본 구성은 3 Decode, 5 Issue, 실행 경로별 1/3/1, IST 128개·8뱅크, PHYREG 64개, Window 8개 × 16슬롯, Window당 분기 체크포인트 4개다. LSQ는 경로 2에서 32개 예약을 관리한다. Commit은 한 사이클에 최대 Decode 폭만큼 진행한다.

## Fetch, Rename, 분기

IM은 요청한 {flow, PC}를 보존하고 응답을 프로그램 순서로 전달한다. FCL은 한 번에 한 Fetch 번들을 수집하며, NEL은 실제로 Rename할 때 PHY를 할당한다. 번들에서 처음 만난 제어 명령 이후의 응답을 소모하고 예측한 다음 PC에서 Fetch를 다시 시작한다. 순차 주소가 이어지면 같은 Window를 계속 사용한다. 비연속 대상이거나 Window가 가득 차면 닫는다. 이 정책은 같은 Window 안에서 최대 네 분기의 미확정 상태를 허용한다.

분기와 간접 점프는 예측 다음 PC 및 **해당 명령까지의 번들 내 쓰기를 반영한** Rename Map을 저장한다. 직접 점프는 디코드한 즉시값으로 목표 PC를 계산한다. 기본 예측은 fall-through다. 커스텀 예측기는 태그가 있는 요청을 수락하고 응답을 준비·소비 핸드셰이크까지 유지한다. 복구 중 폐기할 응답도 회수해야 한다. EX는 분기 PC와 실제 다음 PC를 반환한다.

체크포인트 FIFO는 도착 순서와 관계없이 태그에 결과를 저장한다. 올바른 예측은 FIFO 선두부터 해제한다. 실패 시 선두 분기가 가장 오래된 Window의 Commit 위치에 도달해야 복구를 시작한다. 그래서 그 앞의 Store나 예외를 건너뛸 수 없다. 분기 해소와 WBC가 다른 클럭에 도착할 수 있다. FDU는 Issue 전 폐기·실행 예외·실제 분기 결과 중 하나로 분기 대기를 끝낸다.

## Squash와 자원 반환

공통 복구기는 Rename을 멈추고 경계 태그와 포함 여부를 방송한다. Issue Guard는 폐기할 RS 출력을 EX에 보내지 않고 소모한다. Result Guard는 늦게 도착한 폐기 대상의 데이터를 차단한다. LSQ는 같은 태그의 두 헤드를 함께 폐기한다. Ready 순서가 다르면 Ready FIFO의 선두를 뒤로 보내며, 아직 짝을 이루지 않은 Order 예약만으로 완료를 보고하지 않는다.

복구 시 활성 Window의 폐기 대상 입장 비트와 완료·폐기 비트를 대조한다. 살아남는 경계 명령의 부작용 승인이 Redirect 이후 완료되는 경우에도 복구 배출이 그 명령의 정상 완료를 먼저 기다리지 않도록 한다. 이미 요청한 IM 응답, Rename 후 대기 중인 NEL Stage 2, 분리된 분기 응답, 커스텀 예측 응답도 배출한다. 그 후 스캐너가 오경로 명령의 **새 PHY**를 한 번만 반환한다. 정상 경로는 Commit된 Window의 **이전 PHY**를 반환한다. 이전 PHY를 읽을 수 있는 명령이 끝난 후에만 이 반환이 가능하다. 이 배출 조건과 순서대로 Window를 해제하는 정책으로 별도 Epoch 없이 태그를 재사용한다.

## 예외와 인터럽트

각 Window는 가장 앞선 예외의 슬롯, cause와 tval을 보존한다. 더 앞선 예외가 늦게 도착하면 교체한다. Commit 커서는 가장 오래된 열린 Window의 유효 접두부를 검사한다. 예외 커서 앞의 결과와 부작용이 확정돼야 해당 예외를 선택한다. 예외 경계는 그 명령을 포함하고, 분기 복구 경계는 분기 자체를 보존한다.

트랩 복원은 Window 시작 Map에서 출발하여 유효한 목적지의 Rename 로그를 한 슬롯씩 재생한다. 예외는 예외 슬롯 직전까지, 인터럽트는 확정된 Window 끝까지 재생한다. CSR 요청에 EPC, cause, tval과 인터럽트 구분을 제공한다. 외부 CSR의 완료 후 벡터 PC로 Redirect한다. IRQ 입력은 레벨 방식이며 종료 시점에 샘플링된다. 비동기 소스의 동기화와 pending 유지, 권한·위임·벡터 선택은 외부 CSR/인터럽트 장치가 담당한다.

## 메모리·CSR 연결 계약

1. 외부 디코더는 메모리 순서가 필요한 명령을 LSQ 경로에 배치한다. 일반 RAM Load는 LSQ가 허용할 때 투기적으로 실행할 수 있다. 같은 주소에 대한 Store→Load 순서는 앞선 Store에 대한 **최종 응답**까지 LSQ 헤드를 유지하여 보장한다. CSR 및 메모리 속성 변경이 후속 접근의 순서에 영향을 주는 경우에도 이 경로 또는 동등한 외부 직렬화가 필요하다.
2. Store/CSR/부작용 있는 MMIO Read의 EX 단계에서는 주소·피연산자를 준비한다. MMU/PMA는 Read의 부작용을 분류한다. 백엔드는 데이터와 PHY 목적지를 보관하고 `i_sidefx_valid/tag`로 준비를 알린다. **준비만으로 정상 WBC를 보내면 안 된다.**
3. 가장 오래된 유효 Commit 위치에서 `o_sidefx_valid && i_sidefx_ready`가 승인된다. 요청은 수락될 때까지 안정적이다. 백엔드는 승인된 작업을 한 번만 실행한다. `i_sidefx_done`이 실제 완료이며 승인과 같은 사이클 또는 이후에 올 수 있다. 성공 시 데이터를 갖춘 정상 WBC도 정확히 한 번 반환한다. Commit은 완료와 WBC를 모두 기다린다. 이 프로토콜에서 되돌릴 수 없는 부작용의 순서 지점은 Commit 선두의 승인이고, 외부에 보이는 `o_commit_fire`는 완료 통보다.
4. 실패 응답은 `i_sidefx_done/error/cause/tval`로 전달한다. 이 경우 RTL이 LSQ 및 PHY 대기를 해제하고 정확한 예외로 넘긴다. 백엔드는 이 응답에 정상 WBC를 중복 전송하지 않는다. 오류를 보고하는 장치가 이미 일부 부작용을 실행했다면 그 장치의 원자성은 별도로 해결해야 한다.
5. EX가 이미 받아서 보관한 미승인 작업은 `o_backend_kill_*`를 보고 취소한다. 늦은 실행은 동일 태그로 종결 응답을 반환한다. 외부 PRF는 `o_wbc_accept`가 허용한 레인만 기록한다. Issue 전에 Guard가 폐기한 명령에는 백엔드가 응답할 의무가 없다. 이미 수락한 Fetch·예측 쿼리·분기·메모리 응답은 무한정 보류할 수 없다.
6. `o_commit_flow`, `o_commit_base_pc`, `o_commit_fire`로 그 사이클에 Commit한 명령을 식별한다. 슬롯 s의 PC는 base + s × PC_STEP이다. 진단용 `i_oryukdo_{issue,result}_kill`은 정상 통합에서 0으로 연결한다.

## FPGA 검증 범위

`scripts/implement.tcl`은 `xc7a200tfbg484-2`, 내부 클럭 20ns의 스케줄러 OOC 재현 스크립트다. 이번 게시 준비에서 OOC 배선은 다시 실행하지 않았다. 이 소스를 포함한 전체 CPU/SoC의 별도 보드 검증과 스케줄러 단독 검증 범위는 [VALIDATION.md](VALIDATION.md)를 참조한다.
