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
import threading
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
        # (a simulator that has only just started can be too slow for its first page)
        for attempt in range(3):
            try:
                return self.d.get(url)
            except Exception as e:
                print(f'  (opening {url} failed: {type(e).__name__})', flush=True)
                if attempt == 2:
                    raise
                time.sleep(10)

    def js(self, expr):
        return self.d.execute_script('return (' + expr + ')')

    def _pointer(self):
        from selenium.webdriver.common.actions.action_builder import ActionBuilder
        from selenium.webdriver.common.actions.pointer_input import PointerInput
        from selenium.webdriver.common.actions import interaction
        a = ActionBuilder(self.d, mouse=PointerInput(interaction.POINTER_TOUCH, 'finger'))
        return a, a.pointer_action

    # WebDriver's touch actions may not reach the page as events Flutter listens to.
    # Each gesture is tried that way first; if the page saw nothing, the same pointer
    # events are sent from JavaScript (and from then on only that way).
    synthetic = None

    def _watch(self):
        self.js("""(window.__seen = 0, window.__watching || (window.__watching = 1,
            ['pointerdown','touchstart','mousedown'].forEach(t => addEventListener(t, () => window.__seen++, true))), 1)""")

    def _js_gesture(self, pts):
        self.js('(' + """function(pts){
            const ev = (type, p, buttons) => {
              const t = document.elementFromPoint(pts[0][0], pts[0][1]) || document.body;
              const o = {clientX: p[0], clientY: p[1], screenX: p[0], screenY: p[1], pointerId: 7, pointerType: 'touch',
                         isPrimary: true, bubbles: true, cancelable: true, composed: true, buttons, button: 0, pressure: buttons ? .5 : 0,
                         width: 10, height: 10, view: window};
              t.dispatchEvent(new PointerEvent(type, o));  // bubbles to the window, where Flutter listens for moves and ups
            };
            ev('pointerdown', pts[0], 1);
            const last = pts[pts.length - 1];
            let i = 1;
            const step = () => {
              if (i < pts.length) { ev('pointermove', pts[i++], 1); setTimeout(step, 16); }
              else ev('pointerup', last, 0);
            };
            setTimeout(step, pts.length > 1 ? 16 : 80);
            return 1;
        }""" + ')(' + json.dumps(pts) + ')')
        time.sleep(0.1 + 0.02 * len(pts))

    def _gesture(self, pts):
        if Safari.synthetic is None:
            self._watch()
        if not Safari.synthetic:
            a, p = self._pointer()
            p.move_to_location(int(pts[0][0]), int(pts[0][1])).pointer_down()
            for x, y in pts[1:]:
                p.move_to_location(int(x), int(y)).pause(0.03)
            if len(pts) == 1:
                p.pause(0.08)
            p.pointer_up()
            a.perform()
            if Safari.synthetic is None:
                Safari.synthetic = not self.js('window.__seen')
                print('  (WebDriver touches reach the page)' if not Safari.synthetic else '  (WebDriver touches don’t reach the page: sending pointer events from JavaScript)', flush=True)
            if not Safari.synthetic:
                return
        self._js_gesture(pts)

    def tap(self, x, y):
        self._gesture([[x, y]])

    def swipe(self, x1, y1, x2, y2):
        self._gesture([[x1 + (x2 - x1) * i / 8, y1 + (y2 - y1) * i / 8] for i in range(9)])

    def _input(self):
        # Flutter's hidden text box for the focused field (iOS won't give it the keyboard
        # after a tap sent from JavaScript, but WebDriver can type into it directly)
        return self.d.execute_script("""
            const a = document.activeElement;
            if (a && a.matches('input, textarea')) return a;
            return document.querySelector('flt-text-editing-host input, flt-text-editing-host textarea, input, textarea');""")

    def type(self, text):
        el = self._input()
        if el is None:
            from selenium.webdriver.common.action_chains import ActionChains
            print('  (no text box to type into; typing at the page)', flush=True)
            ActionChains(self.d).send_keys(text).perform()
        else:
            try:
                el.send_keys(text)
            except Exception as e:
                print('  (WebDriver couldn’t type into it:', str(e).splitlines()[0][:120], '— setting it from JavaScript)', flush=True)
                self.d.execute_script("""const el = arguments[0], t = arguments[1];
                    el.value += t; el.selectionStart = el.selectionEnd = el.value.length;
                    el.dispatchEvent(new InputEvent('input', {bubbles: true, inputType: 'insertText', data: t}));""", el, text)

    def enter(self):
        from selenium.webdriver.common.keys import Keys
        el = self._input()
        try:
            (el.send_keys if el is not None else self.type)(Keys.ENTER)
        except Exception:
            self.d.execute_script("""for (const t of ['keydown', 'keyup'])
                arguments[0].dispatchEvent(new KeyboardEvent(t, {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true}));""", el)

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


_web = None  # signed in to the music server, outside the browser


def server_says(base, song):
    """Why a song won't play, if it's the server that can't get it."""
    try:
        r = _web.open(_request(f'{base}/stream/{song}', headers={'range': 'bytes=0-1'}), timeout=20)
        return f'the server has it (HTTP {r.status})'
    except Exception as e:
        return f'THE SERVER CAN’T GET IT: {e} ' + (e.read(200).decode('utf-8', 'replace') if hasattr(e, 'read') else '')


def _request(*a, **k):
    import urllib.request
    return urllib.request.Request(*a, **k)


def songs_arrive(base, user, password):
    """Whether the music server can get a song from YouTube at all, and fast enough to
    play: cloud machines get refused, or their tunnel dies, and then every step that
    plays something fails for no fault of the app. None if fine, else what's wrong."""
    import urllib.parse
    import urllib.request
    from http.cookiejar import CookieJar
    global _web
    web = _web = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(CookieJar()))
    why = ''
    for attempt in range(3):
        if attempt:
            time.sleep(10)
        try:
            web.open(base + '/login', urllib.parse.urlencode({'user': user, 'password': password}).encode(), timeout=20).read()
            for song in ('XFkzRNyygfk', '1uYWYWPc9HU'):
                t0 = time.time()
                got = len(web.open(f'{base}/stream/{song}', timeout=20).read())
                print(f'  ({song}: {got // 1024} KB in {time.time() - t0:.1f} s)', flush=True)
            return None
        except Exception as e:
            why = f'{type(e).__name__}: {e}'
            if hasattr(e, 'read'):
                why += ' ' + e.read(300).decode('utf-8', 'replace')
            print('  (can’t get a song:', why, ')', flush=True)
    return why


def main():
    kind, base, user, password, out = sys.argv[1:6]
    os.makedirs(out, exist_ok=True)
    if why := songs_arrive(base, user, password):
        print(f'::error::This machine can’t get songs from YouTube ({why}), so the app wasn’t tested. Run it again.')
        sys.exit(1)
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

    refused = {}

    def wait_for(what, cond, secs=20):
        end = time.time() + secs
        while time.time() < end:
            s = state()
            if cond(s):
                return s
            if s['id'] and s['errors'] and s['id'] not in refused:
                refused[s['id']] = server_says(base, s['id'])
                print(f"  ({s['title']}: {refused[s['id']]})", flush=True)
            time.sleep(0.5)
        errs = [e for e in (d.js('(window.__consoleErrors || []).slice(-3)') or []) if e]
        log = d.js('(window.__audioLog || []).slice(-14)') or []
        raise Failed(f'{what} (state: {json.dumps(state())[:400]})' + (f' — page errors: {errs}' if errs else '') + ('\n      audio: ' + '\n      audio: '.join(log) if log else ''))

    def really_plays(what, secs=20):
        # the app's position runs on a clock; this is the browser's own, moving
        at = 'window.__player ? window.__player.currentTime : 0'
        first = d.js(at)
        end = time.time() + secs  # (from here: a busy machine can take long to answer)
        while True:
            time.sleep(0.5)
            now = d.js(at)
            if now > first + 0.4:
                return
            first = min(first, now)
            if time.time() > end:
                break
        log = d.js('(window.__audioLog || []).slice(-25)') or []
        raise Failed(f'{what}: the browser’s player sits at {d.js(at)} s, paused: {d.js("window.__player && window.__player.paused")} (state: {json.dumps(state())[:400]})\n      audio: ' + '\n      audio: '.join(log))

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
        me = """(() => { const x = new XMLHttpRequest(); x.open('GET', '/api/me', false); x.setRequestHeader('x-music', '1'); x.send(); return x.status + ' ' + x.responseText.slice(0, 60); })()"""
        for attempt in range(2):
            d.go(base + '/login')
            time.sleep(3)
            if attempt == 0:
                # as a person would: fill in the form and send it
                d.js(f"(document.getElementById('user').value = {json.dumps(user)}, document.getElementById('password').value = {json.dumps(password)}, document.getElementById('f').submit(), 1)")
            else:
                # the same request, sent from script
                d.js(f"""(() => {{ const x = new XMLHttpRequest(); x.open('POST', '/login', false);
                    x.setRequestHeader('content-type', 'application/x-www-form-urlencoded');
                    x.send('user=' + encodeURIComponent({json.dumps(user)}) + '&password=' + encodeURIComponent({json.dumps(password)}));
                    return x.status; }})()""")
            time.sleep(4)
            try:
                print(f'  (signed in? at {d.js("location.href")}, /api/me says {d.js(me)})', flush=True)
            except Exception as e:
                print('  (couldn’t check the sign-in:', str(e).splitlines()[0][:150], ')', flush=True)
            d.go(base + '/?test')
            end = time.time() + 45
            while time.time() < end:
                try:
                    if d.js("typeof window.musicTest === 'function'") and find('Home'):
                        break
                except Exception:
                    pass
                time.sleep(1)
            else:
                where = d.js('location.href')
                if attempt:
                    raise Failed(f'the app didn’t start (at {where})')
                print(f'  (the app didn’t start, at {where}; signing in again)', flush=True)
                continue
            break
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
            if kind != 'safari':
                raise Failed('no results for “radiohead creep”')
            # an automated iPhone Safari can't give the text box focus with a scripted tap
            test('search', 'radiohead creep')
            time.sleep(6)
            if not find('~Creep', below=150):
                raise Failed('no results for “radiohead creep”, even searching through the test hook')
            return 'typing didn’t reach the text box (automation); searched through the test hook'

    def play_result():
        m = tap('~Creep', below=150)
        s = wait_for('the song didn’t start', lambda s: s['playing'] and s['position'] > 1500 and 'Creep' in (s['title'] or ''), 30)
        really_plays(f"“{s['title']}”")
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
        really_plays(f"“{s['title']}”")
        return f"“{before['title']}” → “{s['title']}”"

    def right_length(s):
        # (Safari has taken the part of a song that had arrived for all of it)
        raw, known = (s.get('rawDuration') or 0) / 1000, s['knownDuration']
        if known and abs(raw - known) > 2:
            raise Failed(f'the browser has the song’s length wrong: {raw:.1f} s, it’s {known} s')

    def song_ends():
        before = state()
        if before.get('rawDuration') and before.get('knownDuration'):
            print(f"  (length: the browser says {before['rawDuration'] / 1000:.0f} s, YouTube {before['knownDuration']} s, the app uses {before['duration'] / 1000:.0f} s)", flush=True)
        right_length(before)
        test('seekEnd', '4')
        s = wait_for('the next song didn’t start after one ended', lambda s: s['id'] != before['id'] and s['playing'] and s['position'] > 1000, 40)
        last = d.js('window.__audioSrcs[window.__audioSrcs.length - 1]') or ''
        if s['id'] not in last:
            raise Failed(f'the title changed but the audio plays {last}')
        really_plays(f"“{s['title']}”, after “{before['title']}” ended")
        return f"“{before['title']}” ended → “{s['title']}”"

    def bare_song_ends():
        # a song from a list that doesn't give its length (some Home shelves): the app has
        # to learn it, or Safari's doubled length leaves it stuck at the real end
        test('playBare', 'XFkzRNyygfk')
        s = wait_for('the song without a length didn’t start', lambda s: s['id'] == 'XFkzRNyygfk' and s['playing'] and s['position'] > 1000, 30)
        s = wait_for('the app never learned the song’s length', lambda s: s.get('knownDuration'), 15)
        note = f"browser says {(s.get('rawDuration') or 0) / 1000:.0f} s, YouTube {s['knownDuration']} s, the app uses {(s['duration'] or 0) / 1000:.0f} s"
        right_length(s)
        really_plays('the song without a length')
        wait_for('the next song wasn’t lined up', lambda s: s['queue'] > 1, 30)
        test('seekEnd', '4')
        wait_for(f'the next song didn’t start after one ended ({note})', lambda s: s['id'] != 'XFkzRNyygfk' and s['playing'], 40)
        really_plays('the song after it')
        return note

    def length_probe():
        # how this browser reads a song's length: as a playlist (what Safari gets), as the
        # plain file (MP4 header's lengths zeroed) and as YouTube sends it (?fix=no), and
        # whether it says when the song has ended
        d.js("""(window.__probe = {}, Object.entries({'playlist': '.m3u8', 'plain file': '', 'as YouTube sends it': '?fix=no'}).forEach(([name, q]) => {
            const r = window.__probe[name] = {};
            const a = new Audio(); a.muted = true; a.preload = 'auto';
            a.addEventListener('loadedmetadata', () => { r.meta = a.duration; });
            a.addEventListener('durationchange', () => { r.dur = a.duration; });
            a.addEventListener('ended', () => { r.ended = a.currentTime; });
            a.addEventListener('error', () => { r.error = a.error && a.error.code; });
            a.src = '/stream/XFkzRNyygfk' + q; r.el = a; a.load();
        }), 1)""")
        for _ in range(25):  # (slow connections: wait for both to know a length)
            time.sleep(1)
            if d.js("Object.values(window.__probe).every(r => r.meta || r.error)"):
                break
        real = d.js("""(() => { const x = new XMLHttpRequest(); x.open('HEAD', '/stream/XFkzRNyygfk', false); x.send(); return +x.getResponseHeader('x-music-length') / 1000; })()""")
        d.js(f"(Object.values(window.__probe).forEach(r => {{ r.el.currentTime = {real} - 3; r.el.play().catch(e => r.play = String(e)); }}), 1)")
        time.sleep(10)
        out = d.js("JSON.stringify(Object.fromEntries(Object.entries(window.__probe).map(([k, r]) => [k, {meta: r.meta, dur: r.dur, now: r.el.duration, ended: r.ended, at: r.el.currentTime, error: r.error, play: r.play}])))")
        d.js("(Object.values(window.__probe).forEach(r => { r.el.pause(); r.el.removeAttribute('src'); r.el.load(); }), 1)")
        return f'real length {real} s; ' + out

    def keeps_time():
        # left to play a while: the app has to show where the song really is (Safari
        # pausing its download used to leave the app on a spinner while the song went on)
        really_plays('before that')
        d.js("window.__player.dispatchEvent(new Event('stalled'))")  # (it may not happen by itself)
        apart = []
        start = d.js('window.__player.currentTime')
        for _ in range(10):
            time.sleep(2)
            real, shown, loading = d.js("""(() => { const s = JSON.parse(window.musicTest('state', ''));
                return [window.__player.currentTime, s.position / 1000, s.loading]; })()""")
            apart.append(abs(real - shown))
            if apart[-1] < 2 and not loading:
                continue
            if len(apart) > 1 and apart[-2] >= 2:
                log = d.js('(window.__audioLog || []).slice(-12)') or []
                raise Failed(f'the app shows {shown:.1f} s (loading: {loading}) while the song is at {real:.1f} s\n      audio: ' + '\n      audio: '.join(log))
        if real < start + 10:
            raise Failed(f'the song only got from {start:.1f} to {real:.1f} s in 20 s')
        return f'{real - start:.0f} s played, at most {max(apart):.1f} s apart'

    def skips():
        # one song after another: each has to really start
        stuck = []
        for i in range(5):
            before = state()['id']
            tap('Next')
            s = wait_for('the next song didn’t load', lambda s: s['id'] != before and not s['loading'], 30)
            try:
                really_plays(f"skip {i + 1}, “{s['title']}”")
            except Failed as e:
                stuck.append(str(e))
                test('seekEnd', '60')
        if stuck:
            raise Failed(f'{len(stuck)} of 5 songs didn’t start\n    ' + '\n    '.join(stuck))

    def pause_resume():
        tap('Pause', which=-1)
        wait_for('pausing didn’t pause', lambda s: not s['playing'], 5)
        time.sleep(0.8)  # (two quick taps on one spot read as a double tap)
        tap('Play', which=-1)
        wait_for('play didn’t resume', lambda s: s['playing'], 10)
        really_plays('after pause and play')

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
        h = d.js('innerHeight')
        d.swipe(195, 150, 195, min(750, h - 20))
        time.sleep(1.5)
        if find('Next') and find('Previous'):
            raise Failed('swiping down didn’t close the player')

    def library():
        tap('Your Library', which=-1)
        time.sleep(2)
        if not find('Liked Songs'):
            raise Failed('the library didn’t open')

    def browse():
        tap('Search', which=-1)
        time.sleep(1.5)
        if find('Clear'):
            tap('Clear')
            time.sleep(1)
        for _ in range(20):
            if find('Browse all'):
                break
            time.sleep(1)
        else:
            raise Failed('no “Browse all” under the search box')
        tiles = [m for m in find('Chill') + find('Focus') + find('Feel good') if m['y'] < d.js('innerHeight') - 160]
        if not tiles:
            raise Failed('no mood tiles in view')
        name = tiles[0]['text']
        tap(name)
        for _ in range(20):
            time.sleep(1)
            if len(test('texts')) > 12 and find('Back'):
                break
        else:
            raise Failed(f'the “{name}” page didn’t fill in')
        tap('Back')
        time.sleep(1.5)
        return f'opened “{name}”'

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
        for _ in range(3):
            if find('Settings'):
                break
            d.swipe(195, 200, 195, 600)
            time.sleep(1)
        tap('Settings')
        time.sleep(2)
        if not find('~Sign out') and not find('~Account') and len(test('texts')) < 5:
            raise Failed('settings didn’t open')

    # a browser that stops answering would hold this up for good
    def give_up():
        print('\nStopped: not done after 25 minutes (the browser may have stopped answering).', flush=True)
        os._exit(1)

    limit = threading.Timer(25 * 60, give_up)
    limit.daemon = True
    limit.start()

    if not step('sign-in', sign_in):
        print('\nThe app never started, so nothing else was tested. Run it again.')
        d.close()
        sys.exit(1)
    step('home', lambda: 'safe area (top right bottom left): ' + d.js("(()=>{const p=document.getElementById('safe-area-probe'); if(!p) return 'no probe'; const c=getComputedStyle(p); return [c.paddingTop,c.paddingRight,c.paddingBottom,c.paddingLeft].join(' ')})()"))
    step('search', search)
    step('play-result', play_result)
    step('full-player', open_player)
    step('next-song', next_song)
    step('pause-resume', pause_resume)
    step('song-ends', song_ends)
    step('keeps-time', keeps_time)
    step('skips', skips)
    step('song-without-length-ends', bare_song_ends)
    step('length-probe', length_probe)
    step('lyrics', lyrics)
    step('close-lyrics', close_lyrics)
    step('queue', queue)
    step('close-queue', close_queue)
    step('close-player', close_player)
    step('library', library)
    step('liked-songs', liked)
    step('back', back)
    step('browse-all', browse)
    step('home-scroll', home_scroll)
    step('settings', settings)

    report = {'steps': steps}
    try:
        report['state'] = state()
        report['audio'] = d.js('window.__audioSrcs')
        report['audioLog'] = d.js('window.__audioLog')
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
