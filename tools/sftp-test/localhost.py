# Loopback only. Use an isolated unprivileged account and a fresh temporary directory.
import paramiko as p, subprocess, secrets, socket, threading, os, tempfile, pathlib
import base64, hashlib
if not os.getuid() or not __debug__:
    raise RuntimeError('Run as a disposable non-root user with assertions enabled')
key = p.RSAKey.generate(2048)
fingerprint = 'SHA256:' + base64.b64encode(hashlib.sha256(key.asbytes()).digest()).decode().rstrip('=')
pw = secrets.token_hex(24)

class Server(p.ServerInterface):
    def check_channel_direct_tcpip_request(self, channel_id, origin, dest):
        if dest == ('fixture.invalid', 22):
            self.direct = channel_id
            return p.OPEN_SUCCEEDED
        return p.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED

    def check_auth_password(self, u, v):
        return p.AUTH_SUCCESSFUL if u == 't' and v == pw else p.AUTH_FAILED

    def check_channel_request(self, k, i):
        return p.OPEN_SUCCEEDED if k == 'session' else p.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED

    def check_channel_exec_request(self, channel, command):
        # Loopback fixture only confirms transport and exit-status reading, not tar.
        def finish():
            channel.send(b'ok')
            channel.send_exit_status(0)
            channel.close()
        threading.Timer(0.05, finish).start()
        return True

    def check_channel_pty_request(self, *a):
        return not only

    def check_channel_shell_request(self, ch):
        if only:
            return False

        def echo():
            while (data := ch.recv(256)):
                ch.sendall(data)
        threading.Thread(target=echo, daemon=True).start()
        return True

    def check_channel_subsystem_request(self, ch, name):
        if name != 'sftp':
            return False
        child = subprocess.Popen(['/usr/lib/openssh/sftp-server'], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

        def send():
            while (data := os.read(child.stdout.fileno(), 65536)):
                ch.sendall(data)

        def recv():
            try:
                while (data := ch.recv(65536)):
                    child.stdin.write(data)
                    child.stdin.flush()
            finally:
                child.stdin.close()
                child.wait()
        for fn in (send, recv):
            threading.Thread(target=fn, daemon=True).start()
        return True
exe = os.path.abspath('check')
for only in (False, True):
    jumping = bool(os.getenv('TEST_JUMP'))
    if (jumping or os.getenv('TEST_RELAY')) and only:
        continue
    inner_key = p.RSAKey.generate(2048)
    inner_hash = 'SHA256:' + base64.b64encode(hashlib.sha256(inner_key.asbytes()).digest()).decode().rstrip('=')
    with tempfile.TemporaryDirectory() as d:
        os.chdir(d)
        pathlib.Path('input').write_bytes(os.urandom(2097163))
        sock = socket.socket()
        sock.bind(('127.0.0.1', 0))
        sock.listen(1)
        sock.settimeout(8)
        kind = (1 if only else 2) if os.getenv('TEST_PROXIES') else 0
        client = subprocess.Popen([exe, str(sock.getsockname()[1]), fingerprint, d] + (['only'] if only else []),
                                  env=dict(os.environ, TEST_SFTP_PW=pw, TEST_PROXY=str(kind), JUMP_FINGERPRINT=inner_hash))
        conn = sock.accept()[0]
        conn.settimeout(8)
        def receive(count):
            data = b''
            while len(data) < count:
                piece = conn.recv(count - len(data))
                assert piece
                data += piece
            return data
        auth = bool(os.getenv('TEST_AUTH_PROXY'))
        if kind == 1:
            if auth:
                assert receive(3) == b'\x05\x01\x02'
                conn.sendall(b'\x05\x02')
                assert receive(7) == b'\x01\x01u\x03a:b'
                conn.sendall(b'\x01\x00')
            else:
                assert receive(3) == b'\x05\x01\x00'
                conn.sendall(b'\x05\x00')
            expected = b'\x05\x01\x00\x03\x0ffixture.invalid\x00\x16'
            assert receive(len(expected)) == expected
            conn.sendall(b'\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x16')
        elif kind == 2:
            expected = b'CONNECT fixture.invalid:22 HTTP/1.1\r\nHost: fixture.invalid:22\r\n\r\n'
            if auth:
                expected = expected[:-2] + b'Proxy-Authorization: Basic ' + base64.b64encode(b'u:a:b') + b'\r\n\r\n'
            assert receive(len(expected)) == expected
            conn.sendall(b'HTTP/1.1 200 Connection established\r\n\r\n')
        t = p.Transport(conn)
        t.add_server_key(key)
        server = Server()
        t.start_server(server=server)
        if os.getenv('TEST_RELAY'):
            peer = p.Transport(sock.accept()[0])
            peer.add_server_key(inner_key)
            peer.start_server(server=Server())
            assert client.wait(timeout=50) == 0
            peer.close(); t.close(); sock.close()
            assert pathlib.Path('input').read_bytes() == pathlib.Path('.sftp-u12345678901234567890123456789012.part').read_bytes()
            print('Two-session streaming relay, source mismatch, cancellation and bytes verified')
            continue
        if jumping:
            terminal = t.accept(12)
            direct = t.accept(12)
            assert direct and direct.chanid == server.direct
            inner = p.Transport(direct)
            inner.add_server_key(inner_key)
            inner.start_server(server=Server())
            assert client.wait(timeout=28) == 0
            inner.close()
            t.close()
            sock.close()
            continue
        assert client.wait(timeout=90) == 0
        t.close()
        sock.close()
        assert pathlib.Path('input').read_bytes() == pathlib.Path('output').read_bytes()
        assert pathlib.Path('input').read_bytes() == pathlib.Path('continued').read_bytes()
        assert pathlib.Path('edited').read_bytes() == pathlib.Path('readback').read_bytes()
        print('Binary and edit roundtrip OK')
