#!/usr/bin/env python3
"""Register Gen3 RTL components and generate a deterministic synthesis file list."""
import argparse
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REGISTRY = ROOT / 'components.json'
IDENT = re.compile(r'[A-Za-z_][A-Za-z0-9_]*\Z')
CORE = ['_element_logics', 'instruction_state_table', 'ready_station',
        'oryukdo_gen3_util', 'oryukdo_gen3_instruction_state_table', 'oryukdo_gen3_ready_station',
        'oryukdo_gen3_dependency_mapper', 'oryukdo_gen3_rename',
        'oryukdo_gen3_fcl', 'oryukdo_gen3_predictor', 'oryukdo_gen3_lsq',
        'oryukdo_gen3_scheduler']


def validate(entry):
    if entry.get('abi') not in (1, 2) or not IDENT.fullmatch(entry.get('module', '')):
        raise ValueError('Expected a supported ABI and a plain SystemVerilog module identifier')
    if not isinstance(entry.get('sources'), list) or not entry['sources']:
        raise ValueError('At least one RTL source is required')
    for name in entry['sources']:
        path = (ROOT / name).resolve()
        if not path.is_relative_to(ROOT) or not path.is_file() or path.suffix not in ('.sv', '.v'):
            raise ValueError(f'Source must be an existing .sv/.v file inside gen3: {name}')
        if any(c.isspace() for c in str(path)) or '+' in str(path):
            raise ValueError('File-list paths cannot contain whitespace or +')
    text = '\n'.join((ROOT / p).read_text() for p in entry['sources'])
    if not re.search(r'\bmodule\s+' + re.escape(entry['module']) + r'\b', text):
        raise ValueError(f"Module {entry['module']} not found in registered sources")


def filelist(registry, predictor='builtin', lsq='builtin', absolute=False):
    entries = [(kind, registry[kind][name]) for kind, name in [('predictor', predictor), ('lsq', lsq)]]
    lines, sources = [], [f'src/RTL/{name}.sv' for name in CORE]
    for kind, entry in entries:
        validate(entry)
        expected = 2 if kind == 'lsq' else 1
        if entry['abi'] != expected:
            raise ValueError(f'{kind} requires ABI {expected}; migrate the ports and parameters before selecting it')
        lines.append(f'+define+ORYUKDO_GEN3_{kind.upper()}={entry["module"]}')
        sources += entry['sources']
    for name in dict.fromkeys(sources):
        lines.append(str((ROOT / name).resolve()) if absolute else name)
    return '\n'.join(lines) + '\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('list')
    reg = sub.add_parser('register')
    reg.add_argument('kind', choices=['predictor', 'lsq'])
    reg.add_argument('name')
    reg.add_argument('--module', required=True)
    reg.add_argument('--source', action='append', required=True, help='Path relative to gen3; repeat for dependencies')
    reg.add_argument('--replace', action='store_true')
    build = sub.add_parser('filelist')
    build.add_argument('--predictor', default='builtin')
    build.add_argument('--lsq', default='builtin')
    build.add_argument('--output', type=Path, default=ROOT / 'files.f')
    build.add_argument('--absolute', action='store_true')
    args = parser.parse_args()
    registry = json.loads(REGISTRY.read_text())
    try:
        if args.command == 'list':
            for kind in ('predictor', 'lsq'):
                for name, entry in registry[kind].items():
                    print(f'{kind:10} {name:16} ABI {entry["abi"]}  {entry["module"]}')
        elif args.command == 'register':
            if not IDENT.fullmatch(args.name) or args.name == 'builtin':
                raise ValueError('Use an identifier other than builtin as the registration name')
            if args.name in registry[args.kind] and not args.replace:
                raise ValueError('Already registered; use --replace to update intentionally')
            entry = dict(abi=2 if args.kind == 'lsq' else 1, module=args.module, sources=args.source)
            validate(entry)
            registry[args.kind][args.name] = entry
            REGISTRY.write_text(json.dumps(registry, indent=2) + '\n')
            print(f'Registered {args.kind}/{args.name}; elaborate and run the Gen3 regressions before using it.')
        else:
            result = filelist(registry, args.predictor, args.lsq, args.absolute)
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(result)
            print(args.output)
    except (ValueError, KeyError) as error:
        parser.error(str(error))


if __name__ == '__main__':
    main()
