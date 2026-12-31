# Loopback only. Use an isolated unprivileged account and a fresh temporary directory.
import paramiko as p, subprocess, secrets, socket, threading, os, tempfile, pathlib
import base64, hashlib
if not os.getuid() or not __debug__:
    raise RuntimeError('Run as a disposable non-root user with assertions enabled')
key = p.RSAKey.generate(2048)
fingerprint = 'SHA256:' + base64.b64encode(hashlib.sha256(key.asbytes()).digest()).decode().rstrip('=')
pw = secrets.token_hex(24)

class Server(p.ServerInterface):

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
    with tempfile.TemporaryDirectory() as d:
        os.chdir(d)
        pathlib.Path('input').write_bytes(os.urandom(2097163))
        sock = socket.socket()
        sock.bind(('127.0.0.1', 0))
        sock.listen(1)
        sock.settimeout(8)
        kind = (1 if only else 2) if os.getenv('TEST_PROXIES') else 0
        client = subprocess.Popen([exe, str(sock.getsockname()[1]), fingerprint, d] + (['only'] if only else []),
                                  env=dict(os.environ, TEST_SFTP_PW=pw, TEST_PROXY=str(kind)))
        conn = sock.accept()[0]
        conn.settimeout(8)
        if kind == 1:
            assert conn.recv(3, socket.MSG_WAITALL) == b'\x05\x01\x00'
            conn.sendall(b'\x05\x00')
            expected = b'\x05\x01\x00\x03\x0ffixture.invalid\x00\x16'
            assert conn.recv(len(expected), socket.MSG_WAITALL) == expected
            conn.sendall(b'\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x16')
        elif kind == 2:
            expected = b'CONNECT fixture.invalid:22 HTTP/1.1\r\nHost: fixture.invalid:22\r\n\r\n'
            assert conn.recv(len(expected), socket.MSG_WAITALL) == expected
            conn.sendall(b'HTTP/1.1 200 Connection established\r\n\r\n')
        t = p.Transport(conn)
        t.add_server_key(key)
        t.start_server(server=Server())
        assert client.wait(timeout=90) == 0
        t.close()
        sock.close()
        assert pathlib.Path('input').read_bytes() == pathlib.Path('output').read_bytes()
        assert pathlib.Path('input').read_bytes() == pathlib.Path('continued').read_bytes()
        assert pathlib.Path('edited').read_bytes() == pathlib.Path('readback').read_bytes()
        print('Binary and edit roundtrip OK')
