import 'dart:convert';

const _esc = HtmlEscape();

/// The sign-in page (plain HTML, so it's quick even on a slow connection).
String loginPage({String next = '/', String user = '', String? error}) => '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#000000">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black">
<meta name="apple-mobile-web-app-title" content="music">
<link rel="manifest" href="/manifest.json">
<link rel="icon" type="image/png" href="/favicon.png">
<link rel="apple-touch-icon" href="/icons/apple-touch-icon.png">
<title>Sign in · music</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; }
  body { margin: 0; min-height: 100vh; min-height: 100dvh; display: grid; place-items: center; background: #000; color: #fff;
    font: 16px/1.4 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; padding: 16px; }
  main { width: 100%; max-width: 340px; }
  img { width: 72px; height: 72px; border-radius: 16px; display: block; margin: 0 auto 20px; }
  h1 { font-size: 26px; text-align: center; margin: 0 0 24px; letter-spacing: -.02em; }
  label { display: block; font-size: 14px; font-weight: 600; margin: 14px 0 6px; }
  input { width: 100%; padding: 12px 14px; border-radius: 8px; border: 1px solid #555; background: #121212; color: #fff; font-size: 16px; }
  input:focus { outline: 2px solid #fff; border-color: transparent; }
  button { width: 100%; margin-top: 24px; padding: 13px; border: 0; border-radius: 999px; background: #fff; color: #000; font-size: 16px; font-weight: 700; cursor: pointer; }
  .err { background: #3a1111; color: #ffb4b4; padding: 10px 12px; border-radius: 8px; font-size: 14px; margin-bottom: 4px; }
  p { color: #a7a7a7; font-size: 13px; text-align: center; margin-top: 22px; }
</style>
</head>
<body>
<main>
  <img src="/icons/Icon-192.png" alt="">
  <h1>Sign in to music</h1>
  ${error == null ? '' : '<div class="err" role="alert">${_esc.convert(error)}</div>'}
  <form method="post" action="/login" id="f">
    <input type="hidden" name="next" value="${_esc.convert(next)}">
    <input type="hidden" name="hash" id="hash" value="">
    <label for="user">Name</label>
    <input id="user" name="user" value="${_esc.convert(user)}" autocomplete="username" autocapitalize="none" autocorrect="off" spellcheck="false" required ${user.isEmpty ? 'autofocus' : ''}>
    <label for="password">Password</label>
    <input id="password" name="password" type="password" autocomplete="current-password" required ${user.isEmpty ? '' : 'autofocus'}>
    <button type="submit">Sign in</button>
  </form>
  <p>Ask whoever runs this music server for a name and password.</p>
</main>
<script>
  // a shared playlist link (…/playlist#…) keeps its playlist through signing in
  document.getElementById('f').addEventListener('submit', function () { document.getElementById('hash').value = location.hash; });
</script>
</body>
</html>
''';
