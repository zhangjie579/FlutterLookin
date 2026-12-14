"""Smoke test for example/lib/native.dart on a Pixel 3a API 34 emulator."""
import json
import os
import re
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request

PACKAGE = 'com.example.flutterlookin_demo'


def adb(*args):
    return subprocess.check_output(['adb', '-s', os.environ['ANDROID_SERIAL'], *args], text=True).strip()


def tap(x, y):
    adb('shell', 'input', 'tap', str(x), str(y))
    time.sleep(1)


def snapshot(engine=''):
    query = urllib.parse.urlencode({'engine': engine})
    with urllib.request.urlopen(url + 'snapshot?' + query, timeout=20) as response:
        data = json.load(response)
    assert data['image'].startswith('iVBOR')
    print(data['engines'], [n.get('text') for n in data['nodes'] if n.get('text')])
    return data


if __name__ == '__main__':
    assert os.environ['ANDROID_SERIAL'].startswith('emulator-')
    assert '1080x2220' in adb('shell', 'wm', 'size')
    adb('shell', 'am', 'start', '-W', '-n', PACKAGE + '/.HybridActivity')
    time.sleep(2)
    pid = adb('shell', 'pidof', PACKAGE)
    logs = adb('logcat', '-d', '--pid=' + pid, '-s', 'FlutterLookin:I')
    remote = next((match.group(0) for line in reversed(logs.splitlines())
                   if (match := re.search(r'http://127\.0\.0\.1:\d+/[a-f0-9-]+/', line))), None)
    assert remote, 'FlutterLookin native session was not found in the app logs'
    port = urllib.parse.urlparse(remote).port
    local = adb('forward', 'tcp:0', f'tcp:{port}')
    try:
        url = remote.replace(f':{port}/', f':{local}/', 1)
        first = snapshot()
        b, a = first['engines']
        assert any(n.get('text') == 'Engine /B' for n in first['nodes'])
        assert any(n.get('text') == 'Engine /A' for n in snapshot(a)['nodes'])
        tap(110, 280)
        assert snapshot(b)['engines'] == [a]
        tap(110, 280)
        assert snapshot(b)['engines'] == [b, a]
        tap(380, 280)
        try:
            snapshot()
            raise AssertionError('Native cover did not suppress the snapshot')
        except urllib.error.HTTPError as error:
            assert error.code == 503 and 'FlutterView' in error.read().decode()
        finally:
            tap(540, 1000)
        assert snapshot()['engines'] == [b, a]
        tap(645, 280)
        try:
            for engine in [a, b]:
                masks = snapshot(engine)['nativeMasks']
                assert len(masks) == 1 and masks[0][0] == 0 and masks[0][2] > 0
        finally:
            tap(100, 1000)
        assert not snapshot().get('nativeMasks')
        print('Hybrid checks passed')
    finally:
        adb('forward', '--remove', f'tcp:{local}')
