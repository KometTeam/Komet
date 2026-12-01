#!/usr/bin/env python3
import pathlib
import re
import sys

PROJECT = pathlib.Path('ios/Runner.xcodeproj/project.pbxproj')
BUNDLE = 'PRODUCT_BUNDLE_IDENTIFIER = ru.komet.app;'
FLAG = 'KOMET_APPSTORE'
SETTING = 'SWIFT_ACTIVE_COMPILATION_CONDITIONS'


def main() -> int:
    lines = PROJECT.read_text().splitlines()
    output: list[str] = []
    marked = 0
    index = 0
    while index < len(lines):
        line = lines[index]
        output.append(line)
        if line.strip() != BUNDLE:
            index += 1
            continue
        marked += 1
        end = index + 1
        while end < len(lines) and '};' not in lines[end]:
            end += 1
        block = lines[index + 1:end]
        setting_at = next(
            (offset for offset, value in enumerate(block)
             if value.strip().startswith(SETTING + ' =')),
            None,
        )
        if setting_at is not None:
            absolute = index + 1 + setting_at
            match = re.search(r'= "?(.*?)"?;', lines[absolute])
            current = match.group(1) if match else ''
            if FLAG not in current.split():
                lines[absolute] = (
                    f'\t\t\t\t{SETTING} = "{current} {FLAG}";'
                    if current
                    else f'\t\t\t\t{SETTING} = {FLAG};'
                )
        else:
            output.append(f'\t\t\t\t{SETTING} = {FLAG};')
        index += 1
    if marked == 0:
        print('Runner build settings were not found', file=sys.stderr)
        return 1
    PROJECT.write_text('\n'.join(output) + '\n')
    print(f'{FLAG} added to {marked} configuration(s)')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
