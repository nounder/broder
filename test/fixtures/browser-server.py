"""Loopback-only fixtures for browser integration tests; stopped by each test."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import time
import threading
import struct
import zlib
from pathlib import Path


def sample_pdf():
    content = b"BT /F1 18 Tf 72 720 Td (Broder PDF test) Tj ET"
    objects = (
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        b"<< /Length %d >>\nstream\n" % len(content) + content + b"\nendstream",
    )
    data = b"%PDF-1.4\n"
    offsets = [0]
    for number, body in enumerate(objects, 1):
        offsets.append(len(data))
        data += b"%d 0 obj\n" % number + body + b"\nendobj\n"
    xref = len(data)
    data += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1)
    data += b"".join(b"%010d 00000 n \n" % offset for offset in offsets[1:])
    return data + b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref)


class Handler(BaseHTTPRequestHandler):
    icon_requests = 0
    tab_loading = threading.Event()
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path == "/engine":
            payload = b"<!doctype html><title>Initial</title><h1>Broder engine fixture</h1><script>document.title='Ladybird in Broder'</script>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path in ("/tab-loading", "/tab-loading-cancel"):
            Handler.tab_loading.clear()
            title = b"Tab cancellation fixture" if self.path.endswith("-cancel") else b"Tab loading fixture"
            payload = b'<!doctype html><title>' + title + b'</title><img src="/tab-loading-resource">'
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/tab-loading-resource":
            Handler.tab_loading.wait(timeout=10)
            self.send_response(204)
            self.end_headers()
        elif self.path == "/tab-loading-release":
            Handler.tab_loading.set()
            self.send_response(204)
            self.end_headers()
        elif self.path.startswith("/basic-auth"):
            if self.headers.get("Authorization") != "Basic dGVzdDpwYXNzd29yZA==":
                self.send_response(401)
                self.send_header("WWW-Authenticate", 'Basic realm="Broder Tests"')
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            payload = b"<!doctype html><title>Authenticated</title><h1>Authenticated</h1>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/dialogs":
            payload = b'''<!doctype html><title>Dialog Checks</title>
              <style>body{font:16px system-ui;background:#edf3ff;padding:36px}
              button,input,textarea,[contenteditable]{font:16px system-ui;padding:12px;margin:8px;display:block}
              [contenteditable]{background:white;border:1px solid #aaa;min-height:50px;width:360px}</style>
              <h1>Dialog Checks</h1><button onclick="alert('This is a website alert.')">Show Alert</button>
              <button onclick="document.getElementById('result').textContent=confirm('Continue with this action?')">Show Confirmation</button>
              <button onclick="document.getElementById('result').textContent=JSON.stringify(prompt('What is your name?', 'Broder'))">Show Prompt</button>
              <a href="/basic-auth">Basic Authentication (test / password)</a>
              <input value="Native editing menu"><textarea>Textarea editing</textarea>
              <div contenteditable>Editable <a href="/two">link text</a></div><p id="result"></p>'''
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path.startswith("/icon.png") or self.path == "/favicon.ico":
            Handler.icon_requests += 1
            if "slow" in self.path:
                time.sleep(0.15)
            def chunk(name, data):
                return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
            # Deliberately large source: the browser must retain a tiny thumbnail.
            payload = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 512, 512, 8, 2, 0, 0, 0))
            payload += chunk(b"IDAT", zlib.compress((b"\x00" + b"\x10\x90\xe0" * 512) * 512)) + chunk(b"IEND", b"")
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/icon.svg":
            payload = b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><rect width="512" height="512" fill="blue"/></svg>'
            self.send_response(200)
            self.send_header("Content-Type", "image/svg+xml")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/icon-count":
            payload = str(Handler.icon_requests).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/icon-oversize":
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", "1048576")
            self.end_headers()
            try:
                self.wfile.write(b"x" * 1048576)
            except (BrokenPipeError, ConnectionResetError):
                pass
        elif self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/target")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/credentials":
            payload = b'''<!doctype html><title>Native Credentials</title>
              <style>body{font:16px system-ui;margin:32px}label{display:block;margin:16px 0}input{font:inherit}</style>
              <h1>Native Credentials</h1>
              <form onsubmit="event.preventDefault()">
                <label>Username <input id="username" autocomplete="username webauthn"></label>
                <label>Password <input id="password" type="password" autocomplete="current-password"></label>
                <label>Verification code <input id="code" autocomplete="one-time-code"></label>
              </form>
              <p><a href="/two">Ordinary link</a></p>
              <a href="/two"><input id="linked-password" type="password" autocomplete="current-password" aria-label="Password inside link"></a>
              <a href="/two"><span id="editable" contenteditable="true">Editable text inside link</span></a>
              <div id="shadow"></div>
              <script>document.getElementById('shadow').attachShadow({mode:'open'}).innerHTML =
                '<a href="/two"><input id="shadow-password" type="password" autocomplete="current-password"></a>';</script>'''
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/ui-check":
            payload = b'''<!doctype html><title>Type-safe UI Check</title><link rel="icon" href="/icon.png">
              <style>body{font:16px system-ui;margin:24px;background:#edf3ff} a{color:#000} a:visited{color:#888}</style>
              <h1>Type-safe UI Check</h1><p id="viewport"></p>
              <p><a href="/two">Second page</a></p><p>Find this sentence. Find another sentence.</p>
              <p><a href="https://app.fastmail.com/mail/Inbox/">Registered Fastmail link</a></p>
              <script>let resizes=0;function stats(){document.getElementById('viewport').textContent=
              'Viewport: '+innerWidth+' x '+innerHeight+'; Resize events: '+resizes}
              addEventListener('resize',()=>{resizes++;stats()});stats()</script>'''
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/visited":
            payload = b'''<!doctype html><title>Visited Links</title>
              <style>body {margin: 0} a {display: block; width: 100px; height: 40px}
              a:link {background: rgb(255, 0, 0)} a:visited {background: rgb(0, 255, 0)}</style>
              <a id="visited-link" href="/redirect">Visit</a>'''
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/download-image.png":
            payload = (Path(__file__).resolve().parents[2] / "src/fixtures/favicon.png").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path in ("/attachment", "/inline-download"):
            payload = b"Broder attachment test\n"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            if self.path == "/attachment":
                self.send_header("Content-Disposition", 'attachment; filename="attachment.txt"')
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/download-page":
            payload = b'''<!doctype html><title>Download checks</title>
              <a id="attachment" href="/attachment">Download attachment</a>
              <script>
              function save(url, name) {
                const a = document.createElement('a');
                a.href = url; a.download = name;
                document.body.append(a); a.click(); a.remove();
              }
              function saveBlob() {
                const url = URL.createObjectURL(new Blob(['Broder blob test\\n'], {type:'text/plain'}));
                save(url, 'blob.txt');
                setTimeout(() => URL.revokeObjectURL(url), 30000);
              }
              </script>'''
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/inline.pdf":
            payload = sample_pdf()
            self.send_response(200)
            self.send_header("Content-Type", "application/pdf")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/download":
            payload = b"Broder download test\n"
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="report.txt"')
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        elif self.path == "/slow":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="slow.bin"')
            self.send_header("Content-Length", str(1024 * 1024 * 8))
            self.end_headers()
            try:
                for _ in range(1024):
                    self.wfile.write(b"x" * 8192)
                    self.wfile.flush()
                    time.sleep(0.01)
            except (BrokenPipeError, ConnectionResetError):
                pass
        elif self.path == "/broder-test-ad.js":
            payload = b"window.adLoaded = true;"
            self.send_response(200)
            self.send_header("Content-Type", "application/javascript")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        else:
            title = "Two" if self.path == "/two" else "One"
            payload = f"""<!doctype html><html><head><title>{title}</title></head><body>
              <h1>{title}</h1><a href="/two">Second page</a>
              <a href="/download">Download report</a>
              <a href="/two" target="_blank">Open tab</a>
              <div class="broder-test-ad">Advertisement</div>
            </body></html>""".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
