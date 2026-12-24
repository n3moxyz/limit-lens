#!/usr/bin/env python3
"""Check Limit Lens end to end without launching it: build, tests and the Claude statusline bridge.

    python3 .claude/skills/verify/verify.py [--only build,tests,bridge]

The bridge checks run the real scripts with a temporary HOME. Nothing reads your Claude or Codex
accounts. Writes report.md and logs to .local/verify/<time>/ (git ignores .local/).
Exit code: 0 no problems, 1 problems found, 2 could not run.
"""
from __future__ import annotations

import argparse
from datetime import datetime
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / '.local' / 'verify' / datetime.now().strftime('%Y%m%d-%H%M%S')
INSTALLER = ROOT / 'script' / 'install_claude_statusline_bridge.sh'
SERVICE = ROOT / 'Services' / 'ClaudeLimitService.swift'
RUN_CAP_SECONDS = 240
started = time.monotonic()
problems: list[str] = []
passed: list[str] = []


def expect(where: str, ok: bool, what: str) -> None:
    (passed if ok else problems).append(f'{where}: {what}')


def run(command: list, **options) -> subprocess.CompletedProcess:
    """Runs in its own process group, so the time cap also stops the compiler's children."""
    left = RUN_CAP_SECONDS - (time.monotonic() - started)
    text = options.pop('input', None)
    child = subprocess.Popen([str(c) for c in command], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, text=True, start_new_session=True, **options)
    try:
        output = child.communicate(text, timeout=max(left, 1))[0]
    except BaseException:
        os.killpg(child.pid, signal.SIGKILL)
        raise
    return subprocess.CompletedProcess(command, child.returncode, output)


def logged(name: str, command: list) -> subprocess.CompletedProcess:
    result = run(command, cwd=ROOT)
    (OUT / f'{name}.txt').write_text(result.stdout, encoding='utf-8')
    return result


def build() -> None:
    result = logged('build', ['swift', 'build'])
    expect('build', result.returncode == 0, 'swift build passes (see build.txt)')
    ours = sorted({line for line in result.stdout.splitlines()
                   if line.startswith(str(ROOT)) and 'warning:' in line})
    expect('build', not ours, f'the compiler gives no warnings for app sources ({len(ours)})')


def tests() -> None:
    result = logged('tests', ['bash', 'script/test.sh'])
    ran = re.search(r'Test run with (\d+) tests?.* passed', result.stdout)
    expect('tests', result.returncode == 0 and bool(ran) and int(ran.group(1)) > 0,
           f'script/test.sh passes {ran.group(1) if ran else 0} tests (see tests.txt)')


def heredoc_bridge() -> str:
    return INSTALLER.read_text(encoding='utf-8').split("<<'BRIDGE'\n", 1)[1].split('\nBRIDGE\n', 1)[0]


def app_bridge() -> str:
    text = SERVICE.read_text(encoding='utf-8')
    return text.split('private var bridgeScript: String {\n        #"""\n', 1)[1].split('\n"""#', 1)[0]


def bridge() -> None:
    """The app reads Claude usage from a cache file that this bridge writes."""
    expect('bridge', heredoc_bridge().strip() == app_bridge().strip(),
           'the installer script and the app write the same bridge')
    payload = {'model': {'id': 'model-x', 'display_name': 'Fixture Model'},
               'rate_limits': {'five_hour': {'used_percentage': 42.5, 'resets_at': 4102444800},
                               'seven_day': {'used_percentage': 7, 'resets_at': 4102444800}},
               'transcript_path': '/private/fixture-transcript.jsonl'}
    with tempfile.TemporaryDirectory(prefix='limit-lens-verify-') as temporary:
        home = Path(temporary)
        env = {'HOME': str(home), 'PATH': '/usr/bin:/bin'}
        claude = home / '.claude'
        claude.mkdir()
        settings = claude / 'settings.json'
        settings.write_text(json.dumps({'model': 'keep-me', 'statusLine': {
            'type': 'command', 'command': 'printf original-status'}}), encoding='utf-8')
        saved = claude / 'limit-lens-statusline-original-command'
        script = claude / 'limit-lens-statusline-bridge.sh'
        cache = home / 'Library/Application Support/LimitLens/claude-rate-limits.json'

        codes = [run(['/bin/sh', INSTALLER], env=env).returncode for _ in range(2)]
        expect('bridge', codes == [0, 0], 'the installer runs twice without an error')
        after = json.loads(settings.read_text(encoding='utf-8'))
        expect('bridge', after.get('model') == 'keep-me' and 'limit-lens' in after['statusLine']['command'],
               'the installer sets the status line and keeps other settings')
        expect('bridge', saved.read_text().strip() == 'printf original-status',
               'a second install keeps the original status command')
        expect('bridge', any((claude / 'backups').iterdir()), 'the installer writes a settings backup')

        result = run(['/bin/sh', script], env=env, input=json.dumps(payload))
        expect('bridge', result.returncode == 0 and result.stdout == 'original-status',
               'the bridge passes the original status line through')
        text = cache.read_text(encoding='utf-8') if cache.exists() else '{}'
        written = json.loads(text)
        expect('bridge', written.get('rate_limits') == payload['rate_limits']
               and written.get('model') == payload['model'], 'the cache holds the model and rate limits')
        expect('bridge', 'transcript' not in text, 'the cache holds no transcript fields')

        for label, bad in (('nonsense', 'not json {'), ('empty', '')):
            result = run(['/bin/sh', script], env=env, input=bad)
            expect('bridge', result.returncode == 0 and cache.read_text(encoding='utf-8') == text,
                   f'{label} input leaves the last cache unchanged')
        expect('bridge', not [p for p in cache.parent.iterdir() if p != cache], 'no temporary cache file is left')

        saved.unlink()
        result = run(['/bin/sh', script], env=env, input=json.dumps(payload))
        expect('bridge', result.stdout.strip() == 'Fixture Model', 'with no original command it prints the model')

        broken = '{"statusLine": '
        settings.write_text(broken, encoding='utf-8')
        result = run(['/bin/sh', INSTALLER], env=env)
        expect('bridge', result.returncode != 0 and settings.read_text(encoding='utf-8') == broken,
               'invalid settings stop the installer and stay unchanged')


def main() -> int:
    groups = {'build': build, 'tests': tests, 'bridge': bridge}
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--only', help='Comma-separated groups: ' + ','.join(groups))
    args = parser.parse_args()
    wanted = args.only.split(',') if args.only else list(groups)
    if set(wanted) - set(groups):
        parser.error(f'unknown group: {",".join(set(wanted) - set(groups))}')
    if {'build', 'tests'} & set(wanted) and not shutil.which('swift'):
        raise OSError('Swift is not installed.')
    OUT.mkdir(parents=True)
    for name in wanted:
        try:
            groups[name]()
        except (KeyError, ValueError, IndexError, FileNotFoundError) as error:
            expect(name, False, f'stopped early: {type(error).__name__}: {error}')

    def listed(items: list[str]) -> str:
        return '\n'.join(f'- {item}' for item in items) or '- None'

    unchecked = [
        'The running app: menu-bar meter, popover, main window, settings, light and dark. It is never launched.',
        'Live Codex and Claude readings (`codex app-server`, `claude auth status`, local history)',
        'Notifications, launch at login and the in-app bridge install button',
    ]
    if args.only:
        unchecked.append(f'Every group outside --only {args.only}')
    (OUT / 'report.md').write_text(
        f'# Limit Lens verify\n\n## Problems\n{listed(problems)}\n\n## Not checked\n{listed(unchecked)}\n\n'
        f'## Completed\n{listed(passed)}\n', encoding='utf-8')
    print('\n'.join(problems) or 'No problems.')
    print(f'{len(passed)} checks passed. Report: {OUT / "report.md"}')
    return 1 if problems else 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, subprocess.TimeoutExpired, KeyboardInterrupt) as error:
        print(f'Could not run: {error}', file=sys.stderr)
        sys.exit(2)
