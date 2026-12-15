"""核对 MAML 契约并离线测量生产 HTML 的息屏像素。需 Python 3、Pillow 和 Chrome。"""
import argparse
import json
import os
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from itertools import product
from pathlib import Path
from zipfile import ZipFile

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
REAR = ROOT / 'apps/rearscreen'
DEVICES = [('mi17pro', 904, 572, 282, 92), ('mi17promax', 976, 596, 296, 96)]
STYLES = ['editorial', 'zen', 'companion', 'flip']
EVENTS = {
    'init': ('rear_paused', '__setRearPaused', 0),
    'pause': ('rear_paused', '__setRearPaused', 1),
    'resume': ('rear_paused', '__setRearPaused', 0),
    'enterEdit': ('rear_edit', '__setEditMode', 1),
    'exitEdit': ('rear_edit', '__setEditMode', 0),
    'enterAod': ('rear_sleep', '__setAod', 1),
    'exitAod': ('rear_sleep', '__setAod', 0),
}


def check(ok, reason):
    if not ok:
        raise ValueError(reason)


def check_template(dev):
    name = 'manifest.dev.xml' if dev else 'manifest.template.xml'
    root = ET.parse(REAR / 'maml' / name)
    view = root.find('WebView')
    expected = ('false', 'true', 'http://127.0.0.1:5178/') if dev else ('true', 'false', 'web/index.html')
    check(tuple(view.get(k) for k in ('local', 'useNetwork', 'uri')) == expected, name)
    binder = root.find(".//ContentProviderBinder[@name='pocketPetState']")
    uri = 'content://com.pocketpet.provider/state' + ('' if dev else '?install=unbound&version=4')
    check(binder.get('uri') == uri and binder.get('queryAtStart') == 'false' and
          binder.get('columns') == 'snapshot_json,receipts_json', name + ' 状态查询')
    check(binder.find('Trigger/WebViewCommand').get('params') ==
          'window.__POCKET_PET_PULL_MAML__ && window.__POCKET_PET_PULL_MAML__()', name + ' 推送')
    for action, target in [('sync', 'State'), ('action', 'Action'), ('haptic', 'Haptic')]:
        cmd = view.find(f"Triggers/Trigger[@action='rear_{action}']/BinderCommand")
        check(cmd.get('name') == 'pocketPet' + target and cmd.get('command') == 'refresh', action)
    triggers = root.findall('ExternalCommands/Trigger')
    check(sorted(t.get('action') for t in triggers) == sorted(EVENTS), name + ' 生命周期事件')
    for trigger in triggers:
        action = trigger.get('action')
        var, fn, flag = EVENTS[action]
        expected = [('VariableCommand', {'name': var, 'type': 'string', 'expression': f"'{flag}'"}),
                    ('WebViewCommand', {'target': 'wv', 'command': 'runjs',
                                        'params': f'window.{fn} && window.{fn}({flag})'})]
        # 仅开发模板试验零帧。恢复帧率在通知页面之前，暂停帧率在通知之后。
        if dev and action in ('pause', 'resume', 'enterAod', 'exitAod'):
            expected.insert(2 if flag else 1, ('FrameRateCommand', {'rate': '0' if flag else '30'}))
        check([(cmd.tag, cmd.attrib) for cmd in trigger] == expected, name + ' ' + action)


def scene(device, form, head, face, neck, style='editorial', x=0, y=0, enabled=True):
    preset, w, h, cutout, radius = device
    adult = ['adultPlain', 'adultInk', 'adultKintsugi', 'adultCloud']
    stage = 'adult' if form in adult else form
    return dict(form=form, pet=dict(stage=stage, unlockedPaths=[0, 1, 2, 3], level=dict(egg=1, baby=3, teen=8, adult=12)[stage],
                evolutionPath=adult.index(form) if stage == 'adult' else 0,
                accessories=dict(head=head, face=face, neck=neck)),
                calibration=dict(preset=preset, canvasWidth=w, canvasHeight=h, cutoutWidth=cutout,
                                 cornerRadius=radius, styleMode=style, offsetX=x, offsetY=y, aodEnabled=enabled),
                sx=6 if x > 0 else -6, sy=6 if y > 0 else -6)


def raster(directory, html, scenes, columns, width, height, survey=False):
    chrome = (os.getenv('CHROME_BIN') or shutil.which('google-chrome') or shutil.which('chromium')
              or '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
    fixture = json.loads((ROOT / 'packages/protocol/rear-golden-case.json').read_text())
    data = dict(snapshot=fixture['expected'], scenes=scenes, columns=columns,
                width=width, height=height, survey=survey)
    harness = Path(__file__).with_name('rearscreen-release-harness.js').read_text()
    script = 'window.rearCheck=' + json.dumps(data).replace('<', r'\u003c') + ';\n' + harness
    page = directory / 'check.html'
    png = directory / 'check.png'
    page.write_text(html.replace('<head>', '<head><script>' + script + '</script>', 1))
    size = columns * width, ((len(scenes) + columns - 1) // columns) * height
    cmd = [chrome, '--headless', '--no-first-run', '--disable-background-networking', '--disable-gpu',
           '--hide-scrollbars', '--force-device-scale-factor=1', '--virtual-time-budget=61000' if survey else '--virtual-time-budget=1000',
           f'--user-data-dir={directory}/profile', f'--window-size={size[0]},{size[1]}']
    png.unlink(missing_ok=True)
    subprocess.run([*cmd, f'--screenshot={png}', page.as_uri()], check=True, timeout=60, capture_output=True)
    with Image.open(png) as image:
        check(image.size == size, f'截图尺寸错误 {image.size}')
        if image.getpixel((0, 0))[:3] == (255, 0, 0):
            dom = subprocess.check_output([*cmd, '--dump-dom', page.as_uri()], timeout=60, text=True)
            raise ValueError(dom.rsplit('REAR_CHECK_ERROR', 1)[-1][:200])
        for i in range(len(scenes)):
            x, y = i % columns * width, i // columns * height
            cell = image.crop((x, y, x + width, y + height)).convert('RGB')
            colors = cell.getcolors(256)
            check(colors and all(r == g == b for _, (r, g, b) in colors), f'第 {i} 格含彩色')
            yield sum(n for n, (r, _, _) in colors if r), cell


def measure(directory, html):
    # 四种入口在 AOD 使用相同的 288px 线稿。先穷举合法配饰，再用最亮组合测整屏。
    forms = ['egg', 'baby', 'teen', 'adultPlain', 'adultInk', 'adultKintsugi', 'adultCloud']
    looks = [(f, h, a, n) for f, h, a, n in product(forms, range(5), range(4), range(6))
             if not (h and a and n)]
    survey = [scene(DEVICES[0], *look) for look in looks]
    counts = [n for n, _ in raster(directory, html, survey, 20, 288, 288, True)]
    check(min(counts) > 0, '线稿空白')
    worst = looks[counts.index(max(counts))]
    print(f'{len(looks)} 种组合，最亮线稿 {worst}，{max(counts)} px')
    for device in DEVICES:
        preset, w, h, cutout, _ = device
        scenes = [scene(device, *worst, style, x, y)
                  for style, x, y in product(STYLES, [-15, 16], [-16, 16])]
        scenes.extend(scene(device, *worst, style, enabled=False) for style in STYLES)
        peak = 0
        for i, (n, cell) in enumerate(raster(directory, html, scenes, 4, w, h)):
            if not scenes[i]['calibration']['aodEnabled']:
                check(n == 0, f'{preset} 第 {i} 格关屏未全黑')
                continue
            check(n * 100 < 8 * w * h, f'{preset} 第 {i} 格亮像素超标')
            check(cell.getbbox() and cell.getbbox()[0] > cutout, f'{preset} 第 {i} 格空白或侵入双摄')
            check(cell.crop((cutout, 0, cutout + 288, h)).getbbox() and
                  cell.crop((cutout + 350, 0, w, h)).getbbox(), f'{preset} 第 {i} 格缺线稿或时钟')
            peak = max(peak, n)
        print(f'{preset} 共 {len(scenes)} 帧，最高 {peak}/{w*h} = {peak/(w*h):.4%}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apk', type=Path, help='同时核对已构建 APK 中的背屏资源')
    args = parser.parse_args()
    for dev in (False, True):
        check_template(dev)
    dist = REAR / 'dist'
    check([p.name for p in dist.iterdir()] == ['index.html'], '生产构建必须只包含 index.html')
    data = (dist / 'index.html').read_bytes()
    assets = {'index.html': data, 'manifest.template.xml': (REAR / 'maml/manifest.template.xml').read_bytes()}
    for name, content in assets.items():
        check((ROOT / 'apps/mobile/assets/rearscreen' / name).read_bytes() == content, '主屏资源不同步 ' + name)
    if args.apk:
        with ZipFile(args.apk) as apk:
            for name, content in assets.items():
                check(apk.read('assets/flutter_assets/assets/rearscreen/' + name) == content, 'APK 资源不一致 ' + name)
        print('APK 背屏资源一致')
    check(len(data) <= 500 * 1024, '生产 HTML 超过 500 KiB')
    check(b'name="pocket-install" content="unbound:4"' in data, '生产 HTML 安装版本不一致')
    print(f'MAML 生命周期通过，生产 HTML {len(data)} B')
    with tempfile.TemporaryDirectory() as temp:
        measure(Path(temp), data.decode())
