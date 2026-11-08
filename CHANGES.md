# 최신 스케줄러 반영 내역

## 저장소 교체 기준

이 변경은 이전 GitHub `main`의 다른 Gen3 구현에 네 파일을 덮어쓴 패치가 아니다.
사용자가 최신 버전으로 지정한 로컬 A/B 통합 계열의 스케줄러로 저장소 내용을
교체한 것이다. 이전 커밋 `d8a8e88949c555339d6e4728ae16d39bf0e2f3e3`은 부모
커밋으로 보존한다. 기존 `gen3/`의 포트, 예제, 테스트 및 선택 모듈 설정을 현재
구현과 혼용하지 않는다.

## 독립 스케줄러 검증본 이후 변경

현재 빌드에 필요한 RTL 소스 20개 중 16개는 로컬 독립 스케줄러 검증본과 동일하다.
이 비교의 기준은 **로컬 독립 작업본**이며, 이전 GitHub `main`이나 최초 ZIP과의
비교가 아니다. 다음 네 파일에 CPU/FPGA 통합 중 수정이 추가됐다.

| 파일 | 수정과 목적 |
|---|---|
| `rtl/oryukdo_flow_control_logic.sv` | 복구 배출 시 폐기 대상의 완료를 기다리도록 변경. MRET 같은 경계 명령의 승인과 복구가 서로 기다리는 상황을 방지. 회수 대상이 없으면 스캔 조기 종료. 슬롯 계산의 조합 의존성을 명시적으로 표현 |
| `rtl/oryukdo_recovery_arbiter.sv` | 예외 원인과 위임 상태가 반영된 시점의 Trap Vector를 Redirect 주소에 반영 |
| `rtl/oryukdo_control_plane.sv` | Window가 열리는 사이클에 이전 Window의 Commit 커서로 분기 복구를 판단하지 않도록 차단 |
| `rtl/oryukdo_scheduler_integrated.sv` | `ASYNC_PORT_ISOLATION` 파라미터 추가. CPU 내부에서는 동기 내부 리셋으로 인터페이스를 제어해 BRAM 제어 경로로 비동기 신호가 전파되는 것을 방지 |

정확한 변경은 [비교 패치](provenance/changes_from_local_standalone.patch)에 보존했다.
최근 Linux 부팅 정지를 해결한 TLB 추가는 CPU의 주소 변환부 변경이며, 이 20개
스케줄러 소스에는 추가 변경을 만들지 않았다.

## 보존한 구조

NEL Rename, IST/PRM 의존성 처리, 경로별 RS, WBC, LSQ, Guard, 매핑 체크포인트,
Flow Window 완료·폐기·Commit 구조를 유지했다. 기본값은 3 Decode / 5 Issue다.
실제 CPU에서는 기존 파라미터를 사용해 Branch/CSR 1, ALU 2, MULDIV 1, LSQ 1로
실행 경로를 구성했다. 실행 유닛 자체는 이 저장소 밖의 CPU 구성 요소다.

최초 ZIP에서 독립 검증본을 만드는 과정에는 폭·인덱스, 리셋과 RAM 기술 방식,
복구·완료 처리 등의 수정도 있었다. `16개 동일 / 4개 변경`을 그 전체 과정의
변경량으로 해석하면 안 된다.
