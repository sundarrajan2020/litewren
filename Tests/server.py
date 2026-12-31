"""Local test pages. Args: port-file, request log."""
import http.server, struct, sys, zlib
log = open(sys.argv[2], "a", buffering=1)
BODY = """<!doctype html><title>%s</title><main><h1>Hi</h1><p>Paragraph</p><div id=news style="height:80px">News</div></main>
<div class=ad-banner>Ad</div><div id=onetrust-consent-sdk>Cookies</div><img src=/own.png><img src="http://127.0.0.1:%d/ad.png">"""
def icon(rgb):
    """A plain 16x16 PNG, coloured by host so tests can tell sites apart."""
    part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", 16, 16, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress((b"\0" + bytes(rgb) * 16) * 16)) + part(b"IEND", b"")
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        log.write(self.path + "\n")
        page = {"/page.html": "Test page", "/other.html": "Other page"}.get(self.path.split("?")[0])
        if self.path == "/favicon.ico":
            data = icon((255, 0, 0) if self.headers["Host"].startswith("localhost") else (0, 0, 255))
            self.send_response(200); self.send_header("Content-Type", "image/png"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data); return
        if self.path == "/popup.html":
            data = b"<!doctype html><title>Popup page</title><script>window.open('/other.html');location.href='data:text/html,<title>Fake</title>'</script>"
            self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data); return
        if self.path == "/file.bin":
            self.send_response(200); self.send_header("Content-Type", "application/octet-stream"); self.send_header("Content-Length", "5"); self.end_headers(); self.wfile.write(b"hello"); return
        data = (BODY % (page, self.server.server_port)).encode() if page else b""
        self.send_response(200 if page else 404)
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", "default-src 'none'; img-src *; style-src 'none'")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(s.server_port))
s.serve_forever()
