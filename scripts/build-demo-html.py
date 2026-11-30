#!/usr/bin/env python3
"""Собирает ДЕМО-приложение в ОДИН html-файл, который открывается без интернета
и без VPN (например, из Telegram): весь код, графика (CanvasKit) и ассеты внутри,
сжаты gzip.

    cd avatar-front && flutter build web --release --dart-define=DEMO_MODE=true --no-web-resources-cdn
    python3 scripts/build-demo-html.py avatar-front/build/web avatar-demo.html
"""
import base64, gzip, json, os, sys

TEMPLATE = '<!DOCTYPE html>\n<html lang="ru">\n<head>\n<meta charset="utf-8">\n<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">\n<title>Аватар — демо</title>\n<style>\n  html, body { margin: 0; height: 100%; background: #0f1b2d; overflow: hidden; }\n  #app { position: fixed; inset: 0; max-width: 480px; margin: 0 auto; background: #f3f5f9; }\n  @media (min-width: 520px) { #app { top: 16px; bottom: 16px; border-radius: 28px; overflow: hidden;\n    box-shadow: 0 30px 60px -20px rgba(0,0,0,.6); } }\n  #splash { position: fixed; inset: 0; display: grid; place-items: center; text-align: center; z-index: 10;\n    background: linear-gradient(160deg, #2468bc, #1d5ba6 45%, #113b72); color: #fff;\n    font: 600 18px/1.4 -apple-system, "Segoe UI", Roboto, sans-serif; padding: 24px; }\n  #splash small { display: block; font-weight: 400; opacity: .85; font-size: 14px; margin-top: 8px; }\n  #splash .logo { width: 72px; height: 72px; border-radius: 20px; background: #f5e326; color: #0f1b2d;\n    display: grid; place-items: center; font-size: 34px; font-weight: 900; margin: 0 auto 16px; }\n</style>\n</head>\n<body>\n<div id="app"></div>\n<div id="splash"><div><div class="logo">А</div>Запускаем «Аватар»…<small id="splash-note">Первый запуск — до 15 секунд. Интернет не нужен.</small></div></div>\n<script>\nconst FILES = __FILES__;\n(async function () {\n  const note = document.getElementById(\'splash-note\');\n  try {\n    if (typeof DecompressionStream === \'undefined\') throw new Error(\'old-browser\');\n    const bytes = {};\n    await Promise.all(Object.keys(FILES).map(async (k) => {\n      const bin = Uint8Array.from(atob(FILES[k][1]), (c) => c.charCodeAt(0));\n      const stream = new Blob([bin]).stream().pipeThrough(new DecompressionStream(\'gzip\'));\n      bytes[k] = new Uint8Array(await new Response(stream).arrayBuffer());\n      FILES[k][1] = null;\n    }));\n    const find = (url) => {\n      let u = String(url).split(\'#\')[0].split(\'?\')[0];\n      try { u = decodeURIComponent(u); } catch (e) {}\n      for (const k in bytes) if (u === k || u.endsWith(\'/\' + k)) return k;\n      return null;\n    };\n    const blobUrls = {};\n    for (const k in bytes) if (FILES[k][0] === \'text/javascript\') {\n      blobUrls[k] = URL.createObjectURL(new Blob([bytes[k]], { type: \'text/javascript\' }));\n    }\n    // Скрипты (main.dart.js, canvaskit.js) — из встроенных данных.\n    const srcDesc = Object.getOwnPropertyDescriptor(HTMLScriptElement.prototype, \'src\');\n    Object.defineProperty(HTMLScriptElement.prototype, \'src\', {\n      configurable: true,\n      get() { return srcDesc.get.call(this); },\n      set(v) { const k = find(v); srcDesc.set.call(this, k && blobUrls[k] ? blobUrls[k] : v); },\n    });\n    // Остальные файлы (wasm, шрифты, ассеты) — через fetch.\n    const realFetch = window.fetch.bind(window);\n    window.fetch = (input, init) => {\n      const url = typeof input === \'string\' ? input : (input && input.url) || String(input);\n      const k = find(url);\n      if (k) return Promise.resolve(new Response(bytes[k], { status: 200, headers: { \'Content-Type\': FILES[k][0] } }));\n      return realFetch(input, init);\n    };\n    // CanvasKit (графика Flutter) поднимаем сами из встроенной копии: загрузчик\n    // Flutter использует готовый window.flutterCanvasKit и не делает import() файла.\n    const ck = await import(blobUrls[\'canvaskit/canvaskit.js\']);\n    window.flutterCanvasKit = await ck.default({\n      instantiateWasm: (imports, done) => {\n        WebAssembly.instantiate(bytes[\'canvaskit/canvaskit.wasm\'], imports)\n          .then((r) => done(r.instance, r.module));\n        return {};\n      },\n    });\n    const s = document.createElement(\'script\');\n    s.textContent = __BOOT__;\n    document.body.appendChild(s);\n    const hide = setInterval(() => {\n      if (document.querySelector(\'flutter-view, flt-glass-pane\')) {\n        document.getElementById(\'splash\').remove(); clearInterval(hide);\n      }\n    }, 300);\n  } catch (e) {\n    note.textContent = e.message === \'old-browser\'\n      ? \'Браузер устарел. Откройте файл в Chrome или Safari (обновлённом).\'\n      : \'Не удалось запустить: \' + e.message + \'. Откройте файл в Chrome или Safari.\';\n  }\n})();\n</script>\n</body>\n</html>\n'


def main(app: str, out: str) -> None:
    files = {
        "main.dart.js": "text/javascript",
        "canvaskit/canvaskit.js": "text/javascript",
        "canvaskit/canvaskit.wasm": "application/wasm",
    }
    types = {"json": "application/json", "otf": "font/otf", "ttf": "font/ttf",
             "png": "image/png", "md": "text/plain; charset=utf-8"}
    for root, _, names in os.walk(os.path.join(app, "assets")):
        for n in names:
            rel = os.path.relpath(os.path.join(root, n), app).replace(os.sep, "/")
            files[rel] = types.get(n.rsplit(".", 1)[-1].lower(), "application/octet-stream")
    packed = {}
    for rel, typ in files.items():
        data = open(os.path.join(app, rel), "rb").read()
        packed[rel] = [typ, base64.b64encode(gzip.compress(data, 9)).decode()]
    boot = open(os.path.join(app, "flutter_bootstrap.js"), encoding="utf-8").read()
    i = boot.rindex("_flutter.loader.load(")
    boot = boot[:i] + """_flutter.loader.load({
  config: { renderer: "canvaskit", canvasKitVariant: "full", canvasKitBaseUrl: "canvaskit/" },
  onEntrypointLoaded: async function (engineInitializer) {
    const appRunner = await engineInitializer.initializeEngine({ hostElement: document.getElementById('app') });
    await appRunner.runApp();
  }
});
"""
    html = TEMPLATE.replace("__FILES__", json.dumps(packed)).replace("__BOOT__", json.dumps(boot))
    open(out, "w", encoding="utf-8").write(html)
    print(f"{out}: {os.path.getsize(out) / 1048576:.1f} MB, files: {len(files)}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
