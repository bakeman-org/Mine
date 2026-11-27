# SPDX-License-Identifier: MIT
"""Private HTTP and authenticated TLS peers. All traffic stays on loopback."""
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import threading
import time

@contextmanager
def servers():
    with tempfile.TemporaryDirectory(prefix='mine-http-') as root:
        work = Path(root)
        cert, key = work/'ca.pem', work/'server.key'
        env = dict(os.environ, OPENSSL_CONF='/dev/null')
        subprocess.run(['openssl','req','-x509','-newkey','rsa:2048','-nodes','-days','1','-subj','/CN=Mine loopback fixture',
                        '-addext','subjectAltName=IP:127.0.0.1','-addext','basicConstraints=critical,CA:TRUE',
                        '-keyout',str(key),'-out',str(cert)],check=True,env=env,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        started, closing, legacy_ack = threading.Event(), threading.Event(), threading.Event()
        class Handler(BaseHTTPRequestHandler):
            protocol_version = 'HTTP/1.1'
            def log_message(self,*args):
                pass
            def send(self,code,body=b'',headers=()):
                self.send_response(code)
                for name, value in headers:
                    self.send_header(name,value)
                self.send_header('Content-Length',str(len(body)))
                self.end_headers()
                try:
                    self.wfile.write(body)
                except (BrokenPipeError,ConnectionResetError):
                    pass
            def do_POST(self):
                body = self.rfile.read(int(self.headers.get('Content-Length','0')))
                if self.path == '/cross':
                    self.send(302,headers=[('Location',other+'/capture')])
                elif self.path == '/preserve':
                    self.send(307,headers=[('Location','/echo')])
                elif self.path == '/echo' and self.headers.get('X-Choice') == 'one, two':
                    self.send(201,body,[('Content-Type','application/octet-stream; charset=utf-8'),('Content-Disposition','attachment; filename="echo.bin"')])
                else:
                    self.send(422)
            def do_GET(self):
                if self.path=='/start':
                    self.send(302,headers=[('Location','/nested/final'),('Set-Cookie','sid=mine; HttpOnly; Path=/nested')])
                elif self.path=='/nested/final':
                    self.send(200 if self.headers.get('Cookie')=='sid=mine' else 403,b'done')
                elif self.path=='/capture':
                    ok=not self.headers.get('Authorization') and not self.headers.get('Cookie')
                    self.send(200 if ok else 403,b'clean')
                elif self.path=='/file':
                    self.send(200,bytes(range(256))*128)
                elif self.path=='/legacy-start':
                    self.send(302,headers=[('Location','/legacy-file'),('Set-Cookie','download=mine; Path=/')])
                elif self.path=='/legacy-ack':
                    legacy_ack.set()
                    self.send(200,b'ack')
                elif self.path=='/legacy-file':
                    if 'download=mine' not in self.headers.get('Cookie',''):
                        self.send(403,b'cookie missing')
                        return
                    body=bytes(range(256))*512
                    self.send_response(200)
                    self.send_header('Content-Length',str(len(body)))
                    self.send_header('Content-Disposition','attachment; filename="update.bin"')
                    self.end_headers()
                    try:
                        self.wfile.write(body[:16384])
                        self.wfile.flush()
                        # Completion-only buffering cannot pass: the delegate must acknowledge
                        # its first data callback before the peer sends the rest of the body.
                        if legacy_ack.wait(2):
                            self.wfile.write(body[16384:])
                        else:
                            self.close_connection=True
                    except (BrokenPipeError,ConnectionResetError):
                        pass
                elif self.path=='/legacy-short':
                    self.send_response(200)
                    self.send_header('Content-Length','65536')
                    self.end_headers()
                    try:
                        self.wfile.write(bytes(range(256))*32)
                        self.wfile.flush()
                    except (BrokenPipeError,ConnectionResetError):
                        pass
                    self.close_connection=True
                elif self.path=='/array.plist':
                    import plistlib
                    self.send(200,plistlib.dumps(['loopback',41],fmt=plistlib.FMT_BINARY))
                elif self.path=='/secure':
                    self.send(200,b'authenticated')
                elif self.path=='/slow':
                    started.set()
                    closing.wait(3)
                    self.send(200,b'expired')
                elif self.path=='/seen':
                    self.send(200,b'yes' if started.wait(3) else b'no')
                elif self.path=='/timeout':
                    closing.wait(.4)
                    self.send(200,b'late')
                else:
                    self.send(404,b'missing')
        pairs=[ThreadingHTTPServer(('127.0.0.1',0),Handler) for _ in range(3)]
        other=f'http://127.0.0.1:{pairs[1].server_port}'
        tls=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert,key)
        pairs[2].socket=tls.wrap_socket(pairs[2].socket,server_side=True)
        threads=[threading.Thread(target=p.serve_forever,kwargs={'poll_interval':.04},daemon=True) for p in pairs]
        for thread in threads:
            thread.start()
        try:
            yield [f'http://127.0.0.1:{pairs[0].server_port}', f'https://127.0.0.1:{pairs[2].server_port}', str(cert),root]
        finally:
            closing.set()
            for peer in pairs:
                peer.shutdown()
                peer.server_close()
            for thread in threads:
                thread.join()
if __name__=='__main__':
    subprocess.run(sys.argv[1:],check=True,timeout=12)
    with servers() as args:
        subprocess.run(sys.argv[1:]+args,check=True,timeout=15)
