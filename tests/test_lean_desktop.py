"""Check the actual session selection, cache bounds and wallpaper size policy."""
from pathlib import Path
import json
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SHELL = ROOT / 'desktop/shell/shell'


class LeanDesktop(unittest.TestCase):
    def profile(self, kib, renderer='pixman', mode='', **initial):
        text = (ROOT / 'desktop/configuration/login-session').read_text()
        code = text[text.index('mem_kib=$(awk'):text.index('# End of memory profile.')]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            (path / 'memory').write_text(f'MemTotal: {kib} kB\n')
            if mode:
                (path / 'profile').write_text(mode + '\n')
            code = code.replace('/proc/meminfo', '"$PWD/memory"').replace(
                '/run/omarchy-a-profile', '"$PWD/profile"')
            code += 'printf "%s/%s/%s" "$OMARCHY_LEAN" "${GSK_RENDERER:-}" "${SDL_RENDER_DRIVER:-}"'
            return subprocess.check_output(['bash', '-euc', code], cwd=path,
                env=dict(PATH='/usr/bin:/bin', WLR_RENDERER=renderer, **initial), text=True, timeout=4)

    def test_threshold_and_unknown_memory(self):
        self.assertEqual(self.profile(1536 * 1024 - 1), '1/cairo/software')
        for kib in (0, 'unknown', 1536 * 1024, 2048 * 1024):
            self.assertEqual(self.profile(kib), '0//')

    def test_gpu_and_caller_choices_survive(self):
        self.assertEqual(self.profile(900000, 'gles2', GSK_RENDERER='vulkan'), '1/vulkan/')
        self.assertEqual(self.profile(900000, SDL_RENDER_DRIVER='custom'), '1/cairo/custom')
        self.assertEqual(self.profile(900000, mode='stock'), '0//')
        self.assertEqual(self.profile(2000000, mode='lean'), '1/cairo/software')
        self.assertEqual(self.profile(2000000, mode='typo'), '0//')

    @unittest.skipUnless(shutil.which('node'), 'needs node')
    def test_actual_decode_and_neighbour_expressions(self):
        home = (SHELL / 'plugins/home/Home.qml').read_text()
        wallpaper = (SHELL / 'Commons/Wallpaper.qml').read_text()
        decode = re.search(r'function decodeSize\(.*?\n  }', wallpaper, re.S).group()
        buf = re.search(r'cacheBuffer: (.*)', home).group(1)
        js = ('const Qt={size:(a,b)=>[a,b]}, tablet=true; let lean=true; ' + decode +
              '\nconst cache=(lean,pageCount,width=375)=>{const Wallpaper={lean};return ' + buf + '};'
              'const phone=decodeSize(null,750,1334), rotated=decodeSize(null,1334,750); lean=false;'
              'console.log(JSON.stringify([phone,rotated,decodeSize(null,750,1334),'
              'cache(true,1),cache(true,7),cache(false,7)]))')
        result = subprocess.check_output(['node', '-e', js], text=True, timeout=5)
        self.assertEqual(json.loads(result), [[768,768],[768,768],[1334,1334],0,375,2250])

    def test_home_handoff_and_lock_guard(self):
        home = (SHELL / 'plugins/home/Home.qml').read_text()
        bg = (SHELL / 'plugins/background/Background.qml').read_text()
        self.assertIn('!Util.isVideoPath(backdrop.displayedBackground)', home)
        self.assertIn('Quickshell.env("OMARCHY_START_LOCKED") === "1"', home)
        self.assertIn('!backdrop.suspended', home)
        self.assertIn('model: root.inHome ? [] : Quickshell.screens', bg)
        self.assertIn('if (inHome) return homeService.stillReady', bg)
        self.assertIn('(!Wallpaper.lean || todayVisited)', home)
        self.assertIn('memoryProfile(): string', home)
