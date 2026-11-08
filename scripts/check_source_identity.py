"""게시한 스케줄러 RTL을 보드 빌드에서 추출한 SHA-256과 대조한다."""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parent.parent
manifest = json.loads((root/'provenance/scheduler_sources.json').read_text(encoding='utf-8'))
listed = (root/'rtl/sources_gen3.f').read_text().splitlines()
expected = [entry['path'] for entry in manifest['files']]
assert listed == expected, '소스 목록과 명세가 다릅니다'
for entry in manifest['files']:
    digest = hashlib.sha256((root/entry['path']).read_bytes()).hexdigest()
    assert digest == entry['sha256'], f"소스 해시 불일치: {entry['path']}"
print(f'PASS 소스 무결성: {len(expected)}개 RTL 파일')
