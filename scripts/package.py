#!/usr/bin/env python3
"""Package the checked-in module tree and record its SHA-256."""
import hashlib
from datetime import datetime
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / 'module'
OUT = ROOT / 'Xiaomi-Charging-V1.10.zip'


def main():
    OUT.parent.mkdir(parents=True, exist_ok=True)
    required = {'customize.sh', 'module.prop', 'common/turbo-charge',
                'common/service.sh', 'common/uninstall.sh', 'common/option.txt',
                'common/fake_charge.sh', 'common/action.sh', 'common/freepps',
                'freepps.prop', 'FreePPS-NOTICES', 'webui_helper.sh',
                'webroot/index.html', 'META-INF/com/google/android/update-binary'}
    files = {p.relative_to(MODULE).as_posix(): p for p in MODULE.rglob('*') if p.is_file()}
    if required - files.keys():
        raise SystemExit(f'Missing files: {sorted(required - files.keys())}')
    now = datetime.now().timetuple()[:6]
    with ZipFile(OUT, 'w', ZIP_DEFLATED, compresslevel=9) as archive:
        for name, path in sorted(files.items()):
            info = ZipInfo(name, date_time=now)
            info.create_system = 3
            executable = name.endswith('.sh') or name.endswith(('update-binary', 'turbo-charge'))
            info.external_attr = (0o100755 if executable else 0o100644) << 16
            info.compress_type = ZIP_DEFLATED
            archive.writestr(info, path.read_bytes(), compresslevel=9)
    with ZipFile(OUT) as archive:
        if archive.testzip() is not None:
            raise SystemExit('ZIP integrity check failed')
    digest = hashlib.sha256(OUT.read_bytes()).hexdigest()
    OUT.with_suffix('.zip.sha256').write_text(f'{digest}  {OUT.name}\n', encoding='utf-8')
    print(f'{OUT.name}: {OUT.stat().st_size} bytes; SHA-256 {digest}')


if __name__ == '__main__':
    main()
