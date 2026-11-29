"""A person using the web app on a phone, scripted: sign in, search, play, skip, let a
song end, open the player, lyrics, queue, library and settings, with a screenshot
after each step and a report of what went wrong.

  # Mobile Safari in the iOS simulator (macOS, after `sudo safaridriver --enable`):
  python3 tool/ui_test.py safari http://localhost:8484 USER PASSWORD out/
  # Chrome with a phone-sized screen, already running with --remote-debugging-port=9333:
  python3 tool/ui_test.py chrome http://127.0.0.1:8484 USER PASSWORD out/

Taps are real taps (touch) at the place the app says a label is drawn (window.musicTest,
lib/core/test_hooks.dart), and typing goes through the phone's keyboard path.
"""
import base64
import json
import os
import sys
import time
import traceback


class Safari:
    """Mobile Safari in an iOS simulator: the ones in $SIM_UDIDS are tried in turn (newest
    iOS first; safaridriver can't always reach the newest)."""

    def __init__(self, out):
        import subprocess
        from selenium import webdriver
        from selenium.webdriver.safari.options import Options
        last = None
        for u in [x for x in os.environ.get('SIM_UDIDS', '').split(',') if x] or [None]:
            try:
                if u:
                    print('simulator', u, flush=True)
                    subprocess.run(['xcrun', 'simctl', 'boot', u])
                    subprocess.run(['xcrun', 'simctl', 'bootstatus', u, '-b'], timeout=600, capture_output=True)
                    subprocess.run(['xcrun', 'simctl', 'launch', u, 'com.apple.mobilesafari'])
                    time.sleep(5)
                o = Options()
                o.set_capability('platformName', 'iOS')
                o.set_capability('safari:useSimulator', True)
                if u:
                    o.set_capability('safari:deviceUDID', u)
                else:
                    o.set_capability('safari:deviceType', 'iPhone')
                self.d = webdriver.Safari(options=o)
                self.d.set_page_load_timeout(60)
                if u:
                    open(f'{out}/udid.txt', 'w').write(u)
                print('connected:', json.dumps(self.d.capabilities)[:400], flush=True)
                return
            except Exception as e:
                last = e
                print('  couldn’t connect:', str(e).splitlines()[0][:300], flush=True)
                if u:
                    subprocess.run(['xcrun', 'simctl', 'shutdown', u])
        raise last

    def go(self, url):
        self.d.get(url)

    def js(self, expr):
        return self.d.execute_script('return (' + expr + ')')

    def _pointer(self):
        from selenium.webdriver.common.actions.action_builder import ActionBuilder
        from selenium.webdriver.common.actions.pointer_input import PointerInput
        from selenium.webdriver.common.actions import interaction
        a = ActionBuilder(self.d, mouse=PointerInput(interaction.POINTER_TOUCH, 'finger'))
        return a, a.pointer_action

    def tap(self, x, y):
        a, p = self._pointer()
        p.move_to_location(int(x), int(y)).pointer_down().pause(0.08).pointer_up()
        a.perform()

    def swipe(self, x1, y1, x2, y2):
        a, p = self._pointer()
        p.move_to_location(int(x1), int(y1)).pointer_down()
        for i in range(1, 9):
            p.move_to_location(int(x1 + (x2 - x1) * i / 8), int(y1 + (y2 - y1) * i / 8)).pause(0.03)
        p.pointer_up()
        a.perform()

    def type(self, text):
        from selenium.webdriver.common.action_chains import ActionChains
        ActionChains(self.d).send_keys(text).perform()

    def enter(self):
        from selenium.webdriver.common.keys import Keys
        self.type(Keys.ENTER)

    def shot(self, path):
        self.d.save_screenshot(path)

    def close(self):
        self.d.quit()


class Chrome:
    """Chrome over the DevTools protocol (port 9333), as an iPhone-sized touch screen."""

    def __init__(self, port=9333, w=390, h=844):
        import urllib.request
        import websockets.sync.client as ws
        page = next(t for t in json.load(urllib.request.urlopen(f'http://127.0.0.1:{port}/json')) if t['type'] == 'page')
        self.ws = ws.connect(page['webSocketDebuggerUrl'], max_size=50_000_000)
        self.n = 0
        self.call('Emulation.setDeviceMetricsOverride', width=w, height=h, deviceScaleFactor=3, mobile=True)
        self.call('Emulation.setTouchEmulationEnabled', enabled=True, maxTouchPoints=5)
        self.call('Emulation.setUserAgentOverride', userAgent='Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1')
        time.sleep(1.5)  # the page lays itself out again at this size

    def call(self, method, **params):
        self.n += 1
        me = self.n
        self.ws.send(json.dumps({'id': me, 'method': method, 'params': params}))
        while True:
            m = json.loads(self.ws.recv())
            if m.get('id') == me:
                if 'error' in m:
                    raise RuntimeError(m['error'])
                return m.get('result', {})

    def go(self, url):
        self.call('Page.navigate', url=url)
        time.sleep(1)

    def js(self, expr):
        r = self.call('Runtime.evaluate', expression=expr, awaitPromise=True, returnByValue=True)
        return r.get('result', {}).get('value')

    def tap(self, x, y):
        self.call('Input.dispatchTouchEvent', type='touchStart', touchPoints=[{'x': x, 'y': y}])
        time.sleep(0.08)
        self.call('Input.dispatchTouchEvent', type='touchEnd', touchPoints=[])

    def swipe(self, x1, y1, x2, y2):
        self.call('Input.dispatchTouchEvent', type='touchStart', touchPoints=[{'x': x1, 'y': y1}])
        for i in range(1, 9):
            self.call('Input.dispatchTouchEvent', type='touchMove', touchPoints=[{'x': x1 + (x2 - x1) * i / 8, 'y': y1 + (y2 - y1) * i / 8}])
            time.sleep(0.03)
        self.call('Input.dispatchTouchEvent', type='touchEnd', touchPoints=[])

    def type(self, text):
        self.call('Input.insertText', text=text)

    def enter(self):
        for t in ('keyDown', 'keyUp'):
            self.call('Input.dispatchKeyEvent', type=t, key='Enter', code='Enter', windowsVirtualKeyCode=13, **({'text': '\r'} if t == 'keyDown' else {}))

    def shot(self, path):
        open(path, 'wb').write(base64.b64decode(self.call('Page.captureScreenshot', format='png')['data']))

    def close(self):
        self.ws.close()


class Failed(Exception):
    pass


def main():
    kind, base, user, password, out = sys.argv[1:6]
    os.makedirs(out, exist_ok=True)
    d = Safari(out) if kind == 'safari' else Chrome()
    steps, n = [], [0]

    def test(cmd, arg=''):
        return json.loads(d.js(f'window.musicTest({json.dumps(cmd)}, {json.dumps(arg)})'))

    def find(q, below=0, above=10_000, covered=False):
        # what a tap would land on; or, with covered, also things under something
        # see-through (like a text field's hint)
        return [m for m in test('find', q) if below < m['y'] < above and (covered or m['top'])]

    def tap(q, which=0, below=0, above=10_000):
        ms = find(q, below, above) or find(q, below, above, covered=True)
        if not ms:
            seen = ', '.join(sorted({m['text'][:30] for m in test('texts') if m['top'] and m['text'].isascii()}))[:600]
            raise Failed(f'no “{q}” on screen (there is: {seen})')
        m = ms[which]
        d.tap(m['x'], m['y'])
        return m

    def state():
        return test('state')

    def wait_for(what, cond, secs=20):
        end = time.time() + secs
        while time.time() < end:
            s = state()
            if cond(s):
                return s
            time.sleep(0.5)
        raise Failed(f'{what} (state: {json.dumps(state())[:400]})')

    def step(name, f):
        n[0] += 1
        t0 = time.time()
        note = ''
        try:
            note = f() or ''
            ok = True
        except Exception as e:
            ok = False
            note = f'{e}' if isinstance(e, Failed) else traceback.format_exc(limit=3)
        try:
            d.shot(f'{out}/{n[0]:02d}-{name}.png')
        except Exception:
            pass
        steps.append({'step': name, 'ok': ok, 'note': note, 'secs': round(time.time() - t0, 1)})
        print(('ok    ' if ok else 'FAIL  ') + name + (f': {note}' if note else ''), flush=True)
        return ok

    def sign_in():
        d.go(base + '/login')
        time.sleep(2)
        d.js(f"(document.getElementById('user').value = {json.dumps(user)}, document.getElementById('password').value = {json.dumps(password)}, document.getElementById('f').submit(), 1)")
        time.sleep(4)
        d.go(base + '/?test')
        end = time.time() + 60
        while time.time() < end:
            try:
                if d.js("typeof window.musicTest === 'function'") and find('Home'):
                    break
            except Exception:
                pass
            time.sleep(1)
        else:
            raise Failed('the app didn’t start')
        time.sleep(3)
        return f"{d.js('innerWidth')}x{d.js('innerHeight')} @{d.js('devicePixelRatio')}x, insets {d.js('getComputedStyle(document.getElementById(\"safe-area-probe\")||document.body).paddingTop')}"

    def search():
        tap('Search', which=-1)
        time.sleep(1.5)
        tap('What do you want to listen to?')
        time.sleep(1.5)
        d.type('radiohead creep')
        time.sleep(0.5)
        d.enter()
        time.sleep(6)
        if not find('~Creep', below=150):
            raise Failed('no results for “radiohead creep”')

    def play_result():
        m = tap('~Creep', below=150)
        s = wait_for('the song didn’t start', lambda s: s['playing'] and s['position'] > 1500 and 'Creep' in (s['title'] or ''), 30)
        return f"tapped “{m['text']}”, playing “{s['title']}”"

    def open_player():
        title = state()['title']
        tap(title, which=-1)
        time.sleep(2)
        if not find('Next'):
            raise Failed('the full player didn’t open')

    def next_song():
        before = state()
        srcs = d.js('window.__audioSrcs.length')
        tap('Next')
        s = wait_for('the next song didn’t play', lambda s: s['id'] != before['id'] and s['playing'] and s['position'] > 1500, 30)
        last = d.js('window.__audioSrcs[window.__audioSrcs.length - 1]') or ''
        if d.js('window.__audioSrcs.length') == srcs or s['id'] not in last:
            raise Failed(f'the title changed to “{s["title"]}” but the audio still plays {last}')
        return f"“{before['title']}” → “{s['title']}”"

    def song_ends():
        before = state()
        test('seekEnd', '4')
        s = wait_for('the next song didn’t start after one ended', lambda s: s['id'] != before['id'] and s['playing'] and s['position'] > 1000, 40)
        last = d.js('window.__audioSrcs[window.__audioSrcs.length - 1]') or ''
        if s['id'] not in last:
            raise Failed(f'the title changed but the audio plays {last}')
        return f"“{before['title']}” ended → “{s['title']}”"

    def pause_resume():
        tap('Pause', which=-1)
        wait_for('pausing didn’t pause', lambda s: not s['playing'], 5)
        tap('Play', which=-1)
        wait_for('play didn’t resume', lambda s: s['playing'], 10)

    def lyrics():
        tap('Lyrics')
        time.sleep(4)

    def close_lyrics():
        tap('Lyrics')
        time.sleep(1.5)
        if not find('Queue'):
            raise Failed('the player isn’t showing any more')

    def close_queue():
        if find('Close'):
            tap('Close')
        else:
            tap('Queue')
        time.sleep(1.5)

    def queue():
        tap('Queue')
        time.sleep(2)
        if not find('~Next') and not find('~Up next') and not find('~queue'):
            raise Failed('the queue doesn’t list what’s next')

    def close_player():
        d.swipe(195, 150, 195, 750)
        time.sleep(1.5)
        if find('Next') and find('Previous'):
            raise Failed('swiping down didn’t close the player')

    def library():
        tap('Your Library', which=-1)
        time.sleep(2)

    def liked():
        tap('Liked Songs')
        time.sleep(2)

    def back():
        tap('Back')
        time.sleep(1.5)

    def home_scroll():
        tap('Home', which=-1)
        time.sleep(2)
        d.swipe(195, 600, 195, 200)
        time.sleep(1.5)

    def settings():
        d.swipe(195, 200, 195, 600)
        time.sleep(1)
        tap('Settings')
        time.sleep(2)

    step('sign-in', sign_in)
    step('home', lambda: None)
    step('search', search)
    step('play-result', play_result)
    step('full-player', open_player)
    step('next-song', next_song)
    step('pause-resume', pause_resume)
    step('song-ends', song_ends)
    step('lyrics', lyrics)
    step('close-lyrics', close_lyrics)
    step('queue', queue)
    step('close-queue', close_queue)
    step('close-player', close_player)
    step('library', library)
    step('liked-songs', liked)
    step('back', back)
    step('home-scroll', home_scroll)
    step('settings', settings)

    report = {'steps': steps}
    try:
        report['state'] = state()
        report['audio'] = d.js('window.__audioSrcs')
        report['console'] = d.js('window.__consoleErrors')
    except Exception as e:
        report['state'] = f'{e}'
    json.dump(report, open(f'{out}/report.json', 'w'), indent=1)
    bad = [s['step'] for s in steps if not s['ok']]
    print(f"\n{len(steps) - len(bad)} of {len(steps)} steps passed" + (f"; failed: {', '.join(bad)}" if bad else ''))
    if report.get('console'):
        print('console errors:', *report['console'][:20], sep='\n  ')
    d.close()
    sys.exit(1 if bad else 0)


main()
