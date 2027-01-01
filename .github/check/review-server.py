# レビューの送り先の代わり。受け取った物を保存して「成功」を返すだけ（本物の受け取り口には送らない）
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        open(sys.argv[1], 'ab').write(self.rfile.read(int(self.headers['Content-Length'])) + b'\n')
        self.send_response(200); self.send_header('Content-Type', 'application/json'); self.end_headers(); self.wfile.write(b'{"ok":true}')
    def log_message(self, *a): pass
http.server.HTTPServer(('127.0.0.1', 8765), H).serve_forever()
