#!/usr/bin/env python3
"""Elaborate and execute the supported width matrix; assert actual parallel transfers."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
from components import ROOT, REGISTRY, filelist

CONFIGURATIONS = {
    '1d3i': dict(DECODE=1, EX_LANES=3, MEM_EX_LANES=1, AGU_LANES=1, MEM_RESULTS=1, MEM_OUTSTANDING=1),
    '2d5i': dict(DECODE=2, EX_LANES=5, MEM_EX_LANES=1, AGU_LANES=1, MEM_RESULTS=1),
    '3d5i': dict(DECODE=3, EX_LANES=5, MEM_EX_LANES=1, AGU_LANES=1, MEM_RESULTS=1),
    '3d6i': dict(DECODE=3, EX_LANES=6),
    '4d7i': dict(DECODE=4, EX_LANES=7, MEM_OUTSTANDING=6, MEM_TAGGED_RESPONSES=1),
    'full_capacity': dict(DECODE=3, EX_LANES=6, WINDOWS=8, WINDOW_SIZE=16, PHY=64, LSQ_DEPTH=32, ENTRIES=128),
    'independent': dict(DECODE=4, DISPATCH=2, RETURNS=1, EX_LANES=5, EX_RESULTS=3, AGU_LANES=3,
                        MEM_RESULTS=1, MEM_OUTSTANDING=3, MEM_TAGGED_RESPONSES=1),
    'single_window': dict(DECODE=3, EX_LANES=5, MEM_EX_LANES=1, AGU_LANES=1, MEM_RESULTS=1, MEM_OUTSTANDING=2, WINDOWS=1, WINDOW_SIZE=5, PHY=20, LSQ_DEPTH=5, ENTRIES=17),
    'tiny_windows': dict(DECODE=4, EX_LANES=7, WINDOWS=3, WINDOW_SIZE=1, PHY=19, LSQ_DEPTH=3, MEM_OUTSTANDING=3, ENTRIES=17, ISSUE=3),
    'pressure': dict(DECODE=4, EX_LANES=7, WINDOWS=3, WINDOW_SIZE=3, PHY=19,
                     LSQ_DEPTH=3, ENTRIES=17, ISSUE=3, UPDATES=2, MEM_OUTSTANDING=3, MEM_TAGGED_RESPONSES=1),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verilator', default=os.environ.get('VERILATOR', 'verilator'))
    parser.add_argument('--configuration', choices=list(CONFIGURATIONS))
    parser.add_argument('--case', type=int, choices=range(13))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--predictor', default='builtin')
    parser.add_argument('--lsq', default='builtin')
    parser.add_argument('--output', type=Path, default=ROOT/'build/widths')
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    selected = filelist(json.loads(REGISTRY.read_text()), args.predictor, args.lsq, absolute=True)
    sources = [Path(p) for p in selected.splitlines() if not p.startswith('+')]
    sources += [ROOT/'src/TB/tb_gen3_width.sv']
    hashes = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}

    def run(configuration):
        params = CONFIGURATIONS[configuration]
        output = args.output/configuration
        output.mkdir(parents=True, exist_ok=True)
        records = []
        with tempfile.TemporaryDirectory(prefix='gen3-width-') as temp:
            build = Path(temp)
            (build/'files.f').write_text(selected)
            cmd = [args.verilator, '--binary', '--timing', '--assert', '--unroll-count', '1024',
                   '-Wno-fatal', '-Werror-LATCH', '--top-module', 'tb_gen3_width', '-j', '2',
                   '--Mdir', str(build/'obj'), '-f', str(build/'files.f'), str(sources[-1])]
            cmd += [f'-G{k}={v}' for k, v in params.items()]
            with (output/'build.log').open('w') as log:
                log.write(' '.join(cmd)+'\n'); log.flush()
                result = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, timeout=900)
            if result.returncode:
                return dict(configuration=configuration, parameters=params, build_exit=result.returncode, cases=[], passed=False)
            for case in ([args.case] if args.case is not None else range(13)):
                result = subprocess.run([str(build/'obj/Vtb_gen3_width'), f'+TEST={case}'], capture_output=True, text=True, timeout=120)
                (output/f'case_{case}.log').write_text(result.stdout+result.stderr)
                passed = result.returncode==0 and 'PASS gen3 width' in result.stdout
                records.append(dict(case=case, passed=passed, exit_code=result.returncode,
                                    metrics=next((line for line in result.stdout.splitlines() if line.startswith('PASS gen3 width')), '')))
                print(f'{configuration} case {case}: {"PASS" if passed else "FAIL"}', flush=True)
        return dict(configuration=configuration, parameters=params, cases=records, passed=all(r['passed'] for r in records))

    configs = [args.configuration] if args.configuration else list(CONFIGURATIONS)
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        reports = list(pool.map(run, configs))
    for p in sources:
        if hashlib.sha256(p.read_bytes()).hexdigest()!=hashes[str(p.relative_to(ROOT))]:
            raise RuntimeError('Sources changed during testing; rerun a stable snapshot')
    (args.output/'results.json').write_text(json.dumps(dict(predictor=args.predictor, lsq=args.lsq,
        configurations=reports, source_hashes=hashes), indent=2)+'\n')
    raise SystemExit(any(not r['passed'] for r in reports))


if __name__=='__main__':
    main()
