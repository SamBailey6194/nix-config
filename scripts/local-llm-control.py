#!/usr/bin/env python3
"""Select and tune one model while retaining the NixOS llama-swap sandbox."""
import argparse
import copy
import json
import os
import re
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

BASE = Path('/etc/local-llm/control.json')
RUNTIME = Path('/run/local-llm')
DROPIN = Path('/run/systemd/system/llama-swap.service.d/50-local-model.conf')
# Preserve the registered model, full context and loopback/OpenCode routing.
# Credentials belong in runtime environment files, not CLI flags/config output.
FIXED = {'--host', '--port', '--alias', '-a', '--model', '-m', '--hf-repo', '-hfr',
         '--hf-file', '-hff', '-hf', '--hf-token', '-hft', '--api-key', '--api-key-file',
         '--ctx-size', '-c', '--fit-ctx', '-fitc', '--parallel', '-np',
         '--chat-template', '--chat-template-file', '--offline', '--no-mmproj', '--mmproj-auto'}
# Runtime tuning is an allow-list: anything else could load an unpinned file
# (--lora, --control-vector, -hff, --mmproj*, draft models, --override-kv),
# turn on llama-server's built-in file and shell tools (--tools, --agent), or
# write outside the sandbox's intent (--slot-save-path). Placement, threads,
# batching, cache types and sampling defaults only change how the pinned model
# runs. Checked against llama-server --help for the pinned build.
TUNING = {
    '-t', '--threads', '-tb', '--threads-batch', '-C', '--cpu-mask', '--numa', '--prio', '--poll',
    '-b', '--batch-size', '-ub', '--ubatch-size', '-cb', '--cont-batching', '--no-warmup',
    '-ngl', '--n-gpu-layers', '--gpu-layers', '-ot', '--override-tensor', '-ncmoe', '--n-cpu-moe',
    '-cmoe', '--cpu-moe', '-sm', '--split-mode', '-ts', '--tensor-split', '-mg', '--main-gpu',
    '-dev', '--device', '-fit', '--fit', '-fitt', '--fit-target', '-lm', '--load-mode',
    '-lzm', '--lazy-mode', '--no-op-offload', '--swa-full', '-cram', '--cache-ram',
    '-ctk', '--cache-type-k', '-ctv', '--cache-type-v', '-fa', '--flash-attn',
    '-kvo', '--kv-offload', '-nkvo', '--no-kv-offload',
    '--temp', '--top-k', '--top-p', '--min-p', '--repeat-penalty', '--repeat-last-n',
    '--presence-penalty', '--frequency-penalty', '-s', '--seed', '-n', '--n-predict',
    '-rea', '--reasoning', '--reasoning-budget', '--reasoning-effort', '--reasoning-format',
    '--chat-template-kwargs',
}
NUMBER = re.compile(r'^-\d+(\.\d+)?$')


def select_model(base, model, flags):
    if model not in base['settings']['models']:
        raise ValueError(f'Unknown model: {model}. Run just llama-models.')
    for arg in flags:
        key = arg.split('=', 1)[0]
        if not arg.startswith('-') or NUMBER.match(arg):
            continue  # a value (negative numbers included)
        if key in FIXED:
            raise ValueError(f'{key} is managed: keep the pinned model, template, full context, one slot '
                             'and the OpenCode endpoint')
        if key not in TUNING:
            raise ValueError(f'{key} is not an allowed tuning flag (placement, threads, batching, cache types, '
                             'sampling); see TUNING in scripts/local-llm-control.py')
    settings = copy.deepcopy(base['settings'])
    selected = settings['models'][model]
    # Older installed catalogues capped HTTP admission at one as well as
    # inference. Allow the single-slot server to queue overlapping client
    # requests, including before the next rebuild deploys the new catalogue.
    if selected.get('concurrencyLimit') == 1:
        selected['concurrencyLimit'] = 10
    selected['cmd'] += (' ' + shlex.join(flags)) if flags else ''
    settings['models'] = {model: selected}
    return settings


def atomic_write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as stream:
        temporary = Path(stream.name)
        stream.write(content)
    os.chmod(temporary, 0o644)
    os.replace(temporary, path)


def systemctl(*arguments):
    subprocess.run(['systemctl', *arguments], check=True)


def run_unit(unit):
    """Start a oneshot unit, showing its output; raise if it fails."""
    follow = subprocess.Popen(['journalctl', '--follow', '--lines=0', '--output=cat', '--unit', unit])
    try:
        time.sleep(0.5)
        result = subprocess.run(['systemctl', 'start', unit])
        time.sleep(0.5)
    finally:
        follow.terminate()
        follow.wait()
    if result.returncode:
        raise RuntimeError(f'{unit} failed; see journalctl -u {unit}')


def unit_name(template, instance):
    escaped = subprocess.run(['systemd-escape', '--template', f'{template}@.service', instance],
                             check=True, capture_output=True, text=True)
    return escaped.stdout.strip()


def elevate():
    if os.geteuid() != 0:
        # NixOS grants privileges through this wrapper, not the store binary.
        sudo = '/run/wrappers/bin/sudo'
        os.execv(sudo, [sudo, sys.executable, str(Path(__file__).resolve()), *sys.argv[1:]])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['models', 'plan', 'start', 'stop', 'auto', 'status', 'fetch', 'verify'])
    parser.add_argument('model', nargs='?')
    parser.add_argument('flags', nargs=argparse.REMAINDER)
    args = parser.parse_args()
    base = json.loads(BASE.read_text())
    model = args.model or base['defaultModel']
    if args.action == 'models':
        for key, entry in base['catalog'].items():
            print(f'{key:24} {entry["contextSize"]:7} tokens  {entry["name"]}')
        return
    if args.action == 'status':
        subprocess.run(['systemctl', 'status', '--no-pager', 'llama-swap'])
        try:
            with urllib.request.urlopen(base['url'] + '/running', timeout=3) as response:
                print(response.read().decode())
        except (urllib.error.URLError, TimeoutError):
            print('Local model endpoint is unavailable.')
        return
    selected = select_model(base, model, args.flags) if args.action in ('start', 'plan') else None
    if args.action == 'plan':
        print(selected['models'][model]['cmd'])
        return
    if args.action in ('fetch', 'verify'):
        instance = args.model or ('all' if args.action == 'verify' else None)
        if instance is None:
            raise ValueError('Name a model to fetch (just llama-models).')
        if instance != 'all' and instance not in base['catalog']:
            raise ValueError(f'Unknown model: {instance}. Run just llama-models.')
        elevate()
        run_unit(unit_name(f'local-llm-{args.action}', instance))
        return
    elevate()
    if args.action == 'start':
        # llama-swap is offline: download (or confirm) the pinned files first.
        run_unit(unit_name('local-llm-fetch', model))
        # Write an isolated runtime override; keep the service cache, GPU access,
        # DynamicUser, compute.slice and cgroup memory policy from NixOS.
        atomic_write(RUNTIME / 'config.json', json.dumps(selected, indent=2) + '\n')
        command = f'{base["swapBinary"]} --listen={base["listen"]} --config={RUNTIME}/config.json'
        atomic_write(DROPIN, '[Service]\nExecStart=\nExecStart=' + command + '\n')
        systemctl('daemon-reload')
        systemctl('restart', 'llama-swap')
        for attempt in range(30):
            try:
                with urllib.request.urlopen(base['url'] + '/health', timeout=2) as response:
                    if response.status == 200:
                        break
            except (urllib.error.URLError, TimeoutError):
                if attempt == 29:
                    raise RuntimeError('llama-swap did not become ready; inspect just llama-logs')
                time.sleep(1)
        print(f'Loading {model}; full-context allocation can take time.', flush=True)
        endpoint = base['url'] + '/upstream/' + urllib.parse.quote(model, safe='') + '/health'
        try:
            with urllib.request.urlopen(endpoint, timeout=base['settings']['healthCheckTimeout'] + 30) as response:
                if response.status != 200:
                    raise RuntimeError('Selected model is not healthy')
        except (urllib.error.URLError, TimeoutError):
            raise RuntimeError('Model load failed or timed out; inspect just llama-logs. The service may still be loading.')
        print(f'Ready for OpenCode: llama-cpp/{model} at {base["url"]}/v1')
        return
    systemctl('stop', 'llama-swap')
    DROPIN.unlink(missing_ok=True)
    (RUNTIME / 'config.json').unlink(missing_ok=True)
    systemctl('daemon-reload')
    if args.action == 'auto':
        systemctl('start', 'llama-swap')
        print('Restored the declarative model catalogue and on-demand switching.')
    else:
        print('Local model server stopped; runtime tuning cleared.')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
