"""Summarize a completed Vivado scheduler run, preserving the raw reports."""
from pathlib import Path
import csv
import re
import sys

run = Path(sys.argv[1]).resolve()
lines = ["# PZ-A7200T-SOM FPGA 구현 결과", "",
         "3 Decode / 5 Issue, IST 128, PHYREG 64, 8 Window × 16슬롯, 분기 체크포인트 4개/Window, LSQ ON. Vivado 2022.2, xc7a200tfbg484-2, OOC 내부 단일 클럭 20ns.", "",
         "| 단계 | WNS ns | TNS ns | WHS ns | THS ns | WPWS ns | Slice LUT | FF | BRAM tile |",
         "|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
def read(name):
    return (run / name).read_text(encoding="utf-8", errors="replace")
def field(text, label):
    return re.search(r"^\|\s*" + re.escape(label) + r"\*?\s*\|\s*([\d.]+)", text, re.M)[1]
for stage in ("synth", "opt", "placed", "routed"):
    timing = read(f"{stage}_timing_summary.rpt")
    data = re.search(r"^\s*WNS\(ns\).*\n[^\n]*\n([^\n]+)", timing, re.M)[1].split()
    wns, tns, whs, ths, wpws = [data[i] for i in (0, 1, 4, 5, 8)]
    util = read(f"{stage}_utilization.rpt")
    lut, ff, bram = (field(util, k) for k in ("Slice LUTs", "Slice Registers", "Block RAM Tile"))
    lines.append(f"| {stage} | {wns} | {tns} | {whs} | {ths} | {wpws} | {lut} | {ff} | {bram} |")

route = read("routed_status.rpt")
def nets(label):
    return int(re.search(re.escape(label) + r"\.+\s*:\s*(\d+)", route)[1])
routable, routed, errors = [nets(k) for k in ("of routable nets", "of fully routed nets", "of nets with routing errors")]
passed = min(map(float, (wns, whs, wpws))) >= 0 and errors == 0 and routed == routable
verdict = "PASS" if passed else "FAIL"
lines += ["", f"**50MHz 배선 후 {verdict}.** 배선 대상 {routable:,}개 중 {routed:,}개가 배선됐고 배선 오류는 {errors}개다. 최종 LUT 예산 차이는 {int(lut)-50000:+,}개다.", "",
          "## 최장 setup 경로", ""]
paths = read("routed_paths.rpt")
for key in ("Source", "Destination", "Data Path Delay", "Logic Levels"):
    value = re.search(r"^\s*" + key + r":\s*(.+)", paths, re.M)[1].strip()
    lines.append(f"- {key} `{value}`")
lines += ["", f"동일 배선에서 setup 여유만으로 환산한 주기는 약 {20-float(wns):.3f}ns다. 100MHz의 10ns 제약은 별도 구현과 검증이 필요하다.",
          "", "## 주요 블록 사용량", "", "| 블록 | LUT | FF | RAMB36 | RAMB18 |", "|---|---:|---:|---:|---:|"]
for row in read("routed_hierarchy.rpt").splitlines():
    fields = [x.strip() for x in row.strip("|").split("|")]
    if len(fields) != 10 or not re.match(r"^\|   \S", row) or fields[0].startswith("("):
        continue
    lines.append(f"| {fields[0]} | {fields[2]} | {fields[6]} | {fields[7]} | {fields[8]} |")
lines += ["", "## 블록별 타이밍", "",
          "각 블록의 레지스터에서 출발하거나 해당 레지스터에서 끝나는 가장 느린 경로를 구했다. 블록 경계를 넘는 경로는 양쪽에 포함될 수 있다. 조합 Guard는 보존된 경계 핀을 통과하는 경로로 측정했다. 전체 핀 이름은 `module_paths.tsv`에 있다.", "",
          "| 블록 | 방향 | Slack ns | 데이터 지연 ns | 논리 단계 |", "|---|---|---:|---:|---:|"]
with (run / "module_paths.tsv").open(encoding="utf-8") as f:
    for item in csv.DictReader(f, delimiter="\t"):
        vals = [item.get(k) or "—" for k in ("module","scope","WNS_ns","datapath_ns","logic_levels")]
        lines.append("| " + " | ".join(vals) + " |")
lines += ["", "## DRC 및 적용 범위", ""]
for row in read("routed_drc.rpt").splitlines():
    parts = [x.strip() for x in row.strip("|").split("|")]
    if len(parts)==4 and parts[1] in {"Warning","Critical Warning","Error","Advisory"}:
        lines.append(f"- {parts[0]} ({parts[1]}, {parts[3]}건) — {parts[2]}")
reset_report = run / "reset_fanout.tsv"
if reset_report.exists():
    facts = dict(line.split("\t", 1) for line in read("reset_fanout.tsv").splitlines())
    lines += ["", f"배선 후 비동기 set/reset FF에서 BRAM 입력까지 직접 이어지는 조합 경로의 도착 핀 수는 {facts['async_to_bram_inputs']}개다. 탐색 범위는 BRAM {facts['bram_primitives']}개, 입력 핀 {facts['bram_input_pins']}개다."]
    if int(facts["async_to_bram_inputs"]):
        passed = False
lines += ["", "OOC 포트에는 보드 I/O 지연이 지정되지 않았다. 캐리어 통합 시 전압·핀, clock/reset 생성, 외부 장치와의 공통 리셋 조건을 확인해야 한다. 범용 OOC 포트까지 포함한 실물 동작 또는 100MHz 동작의 판정은 후속 범위다."]
(run / "FPGA_RESULTS.md").write_text("\n".join(lines)+"\n", encoding="utf-8")
print(f"{verdict}: WNS {wns} ns, TNS {tns} ns, WHS {whs} ns, LUT {lut}, FF {ff}, BRAM {bram}")
if not passed:
    sys.exit(1)

