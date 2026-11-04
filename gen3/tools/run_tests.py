#!/usr/bin/env python3
"""Run Gen3 integration tests (Verilator 5+, C++ compiler and make required)."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
from components import ROOT, REGISTRY, filelist


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verilator', default=os.environ.get('VERILATOR', 'verilator'))
    parser.add_argument('--predictor', default='builtin')
    parser.add_argument('--lsq', default='builtin')
    parser.add_argument('--small', action='store_true', help='Non-power-of-two windows, scarce PHY/LSQ, wrap stress')
    parser.add_argument('--case', type=int, choices=range(19))
    parser.add_argument('--output', type=Path, default=ROOT/'build/regression')
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    selected = filelist(json.loads(REGISTRY.read_text()), args.predictor, args.lsq, absolute=True)
    sources = [Path(p) for p in selected.splitlines() if not p.startswith('+')]
    testbenches = ['tb_oryukdo_gen3', 'tb_gen3_lsq', 'tb_gen3_lsq_multi', 'tb_gen3_predictor', 'tb_gen3_dispatch', 'tb_gen3_lsq_select', 'tb_gen3_rename', 'tb_gen3_util', 'tb_gen3_rs', 'tb_gen3_ist', 'tb_gen3_prm']
    sources += [ROOT/'src/TB'/f'{top}.sv' for top in testbenches]
    hashes = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}
    records = []
    with tempfile.TemporaryDirectory(prefix='oryukdo-gen3-') as temp:
        build = Path(temp)
        (build/'files.f').write_text(selected)
        command = [args.verilator, '--binary', '--timing', '--assert', '--unroll-count', '1024',
                   '-Wno-fatal', '-Werror-LATCH', '--top-module', 'tb_oryukdo_gen3', '-j', '2',
                   '--Mdir', str(build/'obj'), '-f', str(build/'files.f'), str(ROOT/'src/TB/tb_oryukdo_gen3.sv')]
        if args.small:
            command += ['-GWINDOWS=3', '-GWINDOW_SIZE=3', '-GPHY=11', '-GLSQ_DEPTH=3']
        with (args.output/'build.log').open('w') as log:
            log.write(' '.join(command)+'\n'); log.flush()
            result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, timeout=600)
        if result.returncode:
            raise SystemExit(f'Build failed: {args.output/"build.log"}')
        cases = [args.case] if args.case is not None else range(19)
        for case in cases:
            result = subprocess.run([str(build/'obj/Vtb_oryukdo_gen3'), f'+TEST={case}'], capture_output=True, text=True, timeout=120)
            (args.output/f'case_{case}.log').write_text(result.stdout+result.stderr)
            passed = result.returncode == 0 and 'PASS gen3' in result.stdout
            records.append(dict(case=case, passed=passed, exit_code=result.returncode))
            print(f'{"PASS" if passed else "FAIL"} case {case}', flush=True)
        if args.case is None:
            for top in testbenches[1:]:
                unit_command = [args.verilator, '--binary', '--timing', '--assert', '--unroll-count', '1024',
                                '-Wno-fatal', '-Werror-LATCH', '--top-module', top, '-j', '2',
                                '--Mdir', str(build/top), '-f', str(build/'files.f'), str(ROOT/'src/TB'/f'{top}.sv')]
                parameters = {}
                if top == 'tb_gen3_lsq_select':
                    parameters = dict(DEPTH=3, DATA_W=64, ADDR_W=8) if args.small else dict(DEPTH=32, DATA_W=32, ADDR_W=8)
                elif top == 'tb_gen3_rename':
                    parameters = dict(ARCH=4, PHY=5, LANES=7, RETURNS=2, RESULTS=2) if args.small else dict(ARCH=16, PHY=64, LANES=4, RETURNS=3, RESULTS=3)
                elif top == 'tb_gen3_util':
                    parameters = dict(N=1, BANKS=1, ROWS=1) if args.small else dict(N=8, BANKS=3, ROWS=5)
                elif top == 'tb_gen3_rs':
                    parameters = dict(WRITES=5, READS=7, ENTRIES=17) if args.small else dict(WRITES=8, READS=3, ENTRIES=128)
                elif top == 'tb_gen3_ist':
                    parameters = dict(DECODE=2, OPERANDS=2, UPDATES=2, ENTRIES=3, ISSUE=3, BANKS=8) if args.small else dict(DECODE=3, OPERANDS=2, UPDATES=5, ENTRIES=128, ISSUE=5, BANKS=8)
                elif top == 'tb_gen3_prm':
                    parameters = dict(DECODE=2, UPDATES=2, DEPTH=2) if args.small else dict(DECODE=4, UPDATES=5, DEPTH=3)
                unit_command += [f'-G{k}={v}' for k, v in parameters.items()]
                with (args.output/f'{top}.build.log').open('w') as log:
                    result = subprocess.run(unit_command, stdout=log, stderr=subprocess.STDOUT, timeout=600)
                if result.returncode:
                    raise SystemExit(f'Build failed: {args.output/f"{top}.build.log"}')
                result = subprocess.run([str(build/top/f'V{top}')], capture_output=True, text=True, timeout=120)
                (args.output/f'{top}.log').write_text(result.stdout+result.stderr)
                passed = result.returncode == 0 and 'PASS gen3' in result.stdout
                records.append(dict(case=top, parameters=parameters, passed=passed, exit_code=result.returncode,
                                    metrics=next((line for line in result.stdout.splitlines() if line.startswith('PASS gen3')), '')))
                print(f'{"PASS" if passed else "FAIL"} {top}', flush=True)
    for p in sources:
        if hashlib.sha256(p.read_bytes()).hexdigest() != hashes[str(p.relative_to(ROOT))]:
            raise RuntimeError('Sources changed during regression; rerun on a stable snapshot')
    report = dict(predictor=args.predictor, lsq=args.lsq, small=args.small, cases=records, source_hashes=hashes)
    (args.output/'results.json').write_text(json.dumps(report, indent=2)+'\n')
    raise SystemExit(any(not record['passed'] for record in records))


if __name__ == '__main__':
    main()
