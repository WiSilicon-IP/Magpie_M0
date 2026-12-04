#!/usr/bin/env python3
"""snap_waveforms.py -- 由 docs/waveform.html 擷取指定流程的靜態 PNG（docs/img/wave_<key>.png）。

GitHub 的 Markdown 不執行 JavaScript，waveform.html 的互動波形無法直接嵌入，
因此以 headless Firefox 逐一只顯示一個流程、截全頁圖，再裁掉多餘空白。
波形內容完全來自 waveform.html（即 VCD），本腳本不修改任何數值。

用法：python3 docs/snap_waveforms.py [key ...]   （不給 key 時用 KEYS）
需要：firefox、Pillow。
"""
import os
import shutil
import subprocess
import sys
import tempfile

from PIL import Image, ImageChops

DOCS = os.path.dirname(os.path.abspath(__file__))
KEYS = ['reset_boot', 'div', 'sram_lw', 'apb_gpio_wr', 'decerr', 'plic_gpio', 'uart_tx_detail']
WIDTH = 1400

# 只留下目標流程的 card：其他元素全部隱藏；強制淺色、隱藏縮放按鈕與 tooltip
INJECT = """<script>
(function(){
  const keep = document.getElementById(%r);
  for (const el of document.body.querySelectorAll('*'))
    if (!(el.contains(keep) || keep.contains(el))) el.style.display = 'none';
  document.body.style.margin = '0'; document.body.style.padding = '12px';
  keep.style.margin = '0';
  for (const b of keep.querySelectorAll('button, .hint')) b.style.display = 'none';
})();
</script>"""


def crop(path):
    im = Image.open(path).convert('RGB')
    bg = Image.new('RGB', im.size, im.getpixel((2, 2)))
    box = ImageChops.difference(im, bg).getbbox()
    if box:
        l, t, r, b = box
        im = im.crop((max(0, l - 10), max(0, t - 10), min(im.width, r + 10), min(im.height, b + 10)))
    im.save(path, optimize=True)


def main(keys):
    src = open(os.path.join(DOCS, 'waveform.html'), encoding='utf-8').read()
    out_dir = os.path.join(DOCS, 'img')
    os.makedirs(out_dir, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix='snapwave-')
    prof = os.path.join(tmp, 'prof')
    os.makedirs(prof)
    # 強制淺色主題（GitHub 深色模式下圖片仍有白底，可讀性一致）
    with open(os.path.join(prof, 'user.js'), 'w') as f:
        f.write('user_pref("ui.systemUsesDarkTheme", 0);\nuser_pref("layout.css.prefers-color-scheme.content-override", 1);\n')
    try:
        for k in keys:
            if 'id="%s"' % k not in src:
                print('skip %s: waveform.html 中沒有此流程' % k)
                continue
            page = os.path.join(tmp, '%s.html' % k)
            with open(page, 'w', encoding='utf-8') as f:
                f.write(src.replace('</body>', INJECT % k + '</body>') if '</body>' in src else src + INJECT % k)
            png = os.path.join(out_dir, 'wave_%s.png' % k)
            subprocess.run(['firefox', '--headless', '--no-remote', '--profile', prof,
                            '--window-size=%d,3600' % WIDTH, '--screenshot', png, 'file://' + page],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=180, check=True)
            crop(png)
            print(png)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    main(sys.argv[1:] or KEYS)
