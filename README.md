# ORYUKDO Gen3 — 오륙도 스케줄러

현재 FPGA 보드에서 Linux를 실행한 CPU에 사용된 **오륙도 스케줄러의 최신 RTL**이다.
EULSUKDO Gen2를 바탕으로 한 A/B 통합 작업본에서 시작해, 컴파일·기능 검증과
FPGA 대응 수정, CPU 연결 중 확인된 복구·트랩·리셋 수정을 반영했다.

이 저장소는 스케줄러와 테스트·문서를 제공한다. RISC-V 실행 유닛, CSR, MMU/TLB,
물리 레지스터 데이터 파일, 전체 SoC, MIG/HDMI IP, 비트스트림 및 SD 이미지는
이 저장소의 빌드 대상에 포함되지 않는다. **이 저장소만으로 Linux CPU나 보드
비트스트림이 만들어지는 것은 아니다.**

## 기준과 변경 이력

2026-11-08에 저장소 내용을 최신 로컬 작업본으로 교체했다. 이전 `main`의
`gen3/src/RTL/oryukdo_gen3_scheduler.sv`와 현재의
`rtl/oryukdo_scheduler_integrated.sv`는 인터페이스와 복구 방식이 다른 구현이다.
이전 버전을 사용하는 프로젝트는 파일 교체만으로 연결할 수 없다.
이전 소스는 Git 이력에 보존된다.

현재 소스의 출발점은 `ORYUKDO-Gen3_AB_integrated_unverified.zip`의 A/B 통합판이다.
`gen2/src/RTL`도 그 작업본에서 가져온 의존 소스이며, 수정되지 않은 Gen2 원본이라는
뜻은 아니다. 독립 스케줄러 검증본 이후 변경된 네 파일의 내용은
[변경 내역](CHANGES.md)에서 설명한다.

## 기본 구성

| 항목 | 기본값 |
|---|---|
| 최상위 모듈 | `oryukdo_gen3_scheduler` |
| Decode / Issue / Commit 최대 폭 | 3 / 5 / 3 |
| IST | 128개 엔트리, 8뱅크 |
| 물리 레지스터 | 64개 |
| Flow Window | 8개 × 16슬롯 |
| 분기 체크포인트 | Window당 4개 |
| 기본 분기 예측 | Static Not Taken, 교체 인터페이스 제공 |
| LSQ | 사용, 32개 엔트리 |

NEL·IST·PRM·RS·WBC와 Flow Window 기반 완료·폐기·Commit 구조를 사용한다.
Decode/Issue 폭과 실행 경로 구성을 파라미터로 조정할 수 있으며, 일반 명령의
비순차 실행과 다중 완료·Commit을 지원한다. 대형 ROB나 별도 Architectural
Register File로 구조를 교체하지 않았다.

분기 복구는 논리→물리 매핑 체크포인트를 사용한다. 예외와 인터럽트는 Window의
Rename 이력을 재생해 필요한 경계의 매핑을 복원한다. Issue/Result/LSQ 경계에서
폐기하고, 이전 응답과 자원 반환을 정리한 뒤 Window를 재사용한다.

## 빌드와 검증

저장소 루트에서 실행한다. Verilator 5.020, C++ 컴파일러, make가 필요하다.

```sh
python3 scripts/check_source_identity.py
bash scripts/verify.sh
```

게시할 소스 그대로 다시 실행하여 **lint 3개, 시뮬레이션 13개가 통과**했다.
테스트에는 3/5/3 병렬 처리, 4개 체크포인트 포화, 복구·폐기, 예외·부작용 경합,
실행 중 리셋, 커스텀 예측기, 장시간 무작위 실행이 포함된다.
[검증 결과](VALIDATION.md)와 [원본 결과 파일](validation/results.json)을 참고한다.

Vivado가 설치된 Windows에서는 다음과 같이 XSIM 테스트를 실행할 수 있다.

```powershell
.\scripts\xsim.ps1 -VivadoBin D:/Xilinx2202/Vivado/2022.2/bin
```

`scripts/implement.tcl`은 스케줄러만 20ns로 구현하는 OOC 스크립트다.
전체 보드 결과와 OOC 결과를 혼동하지 않도록 [검증 범위](VALIDATION.md)를 확인한다.

## CPU 연결 시 주의점

- 전체 소스 목록은 `rtl/sources_gen3.f`다. 최상위 파일 하나만으로 컴파일하지 않는다.
- 외부 PRF는 `o_wbc_accept`가 허용한 결과만 기록한다.
- Store/CSR/MMIO 부작용의 준비·승인·완료와 정상 WBC를 구분한다.
- 수락한 요청의 늦은 응답은 같은 태그로 정리해야 한다.
- 기본 `ASYNC_PORT_ISOLATION=1`은 독립 경계용이다. 출력이 CPU 내부 BRAM 제어
  경로로 되먹임되는 구성에서는 보드 검증 구성처럼 `0`을 사용한다.

상세 포트 계약과 복구 순서는 [아키텍처 설명](ARCHITECTURE.md)에 정리했다.
이 소스를 사용한 전체 SoC의 Linux 쉘 및 상위 DDR 검사는 별도 통합 검증이며,
모든 명령·예외·경합의 완전한 검증을 의미하지 않는다.

## 파일 구성

| 경로 | 내용 |
|---|---|
| `rtl/` | Gen3 통합·복구·Commit·Guard·LSQ |
| `gen2/src/RTL/` | 현재 빌드에 사용하는 IST·PRM·RS·WBC·공통 로직 |
| `tests/` | 스케줄러 및 경계·분기 체크포인트 테스트벤치 |
| `scripts/` | Verilator, XSIM, Vivado 재실행 도구 |
| `validation/` | 이번 게시 준비에서 실행한 결과 |
| `provenance/` | 보드 적용 소스 해시와 독립 작업본 대비 변경 |

라이선스는 기존 저장소의 [Apache License 2.0](LICENSE)을 유지한다.

## 당부
부산이나 김해 거주민, 부산/김해 출향민, 부산/김해 내의 RnD 조직이면 개인/법인 구분하지 않고 아파치 라이선스 2.0을 적용하지 않아도 됩니다.  
부산/김해 관련자들에게는 퍼블릭 도메인으로 배포합니다.
