#!/usr/bin/env python3
"""Exercise Arcus HTTP transfers and clipboard frames over loopback."""
import argparse
import hashlib
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
from threading import Thread
import time
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

PROJECT = Path(__file__).resolve().parents[1]
ROUTES = "/api/localsend/v2/"
MAC = PROJECT / "macOS"
STAGING = ".arcus-staging-91fbc4f4-b484-4ec1-8a83-b091348dfef0"


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(256 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()


def until(condition):
    for _ in range(150):
        if condition():
            return
        time.sleep(0.02)
    assert condition(), "Condition failed to become true"


def available_port():
    with socket.socket() as unused:
        unused.bind(("127.0.0.1", 0))
        return unused.getsockname()[1]


def verify_lost_receipt(binary, port, source, received):
    class Proxy(BaseHTTPRequestHandler):
        def log_message(self, *_): pass

        def do_POST(self):
            body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
            with_backend = HTTPConnection("127.0.0.1", port, timeout=5)
            try:
                with_backend.request("POST", self.path, body)
                response = with_backend.getresponse()
                status, data = response.status, response.read()
            finally:
                with_backend.close()
            if self.path.startswith(ROUTES + "upload?") and status == 200 and not self.server.dropped:
                self.server.dropped = True
                self.close_connection = True
                self.connection.shutdown(socket.SHUT_RDWR)
                return
            if self.path.startswith(ROUTES + "upload-status?") and status == 200:
                self.server.confirmed = True
            self.send_response(status)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    with ThreadingHTTPServer(("127.0.0.1", 0), Proxy) as proxy:
        proxy.dropped = False
        proxy.confirmed = False
        thread = Thread(target=proxy.serve_forever, daemon=True)
        thread.start()
        try:
            subprocess.run([binary, "send", str(proxy.server_port), source], check=True, timeout=15)
            assert proxy.dropped and proxy.confirmed
            assert digest(received / source.name) == digest(source)
            assert list(received.glob("lost-receipt*.txt")) == [received / source.name]
        finally:
            proxy.shutdown()
            thread.join(timeout=5)


def verify(binary, directory, check_timeout, large):
    port = available_port()
    address = ("127.0.0.1", port)
    base = f"http://127.0.0.1:{port}{ROUTES}"
    received = directory / "received"
    received.mkdir()
    probe = subprocess.Popen([binary, "receive", str(port), received])
    try:
        def listening():
            assert probe.poll() is None, "The receiver exited before it started"
            try:
                with socket.create_connection(address, timeout=0.2):
                    return True
            except OSError:
                return False

        until(listening)

        identity = dict(alias="curl", version="2.0", arcusChat=True, deviceModel="test", deviceType="desktop",
                        fingerprint="curl-test", port=port, protocol="http", download=False)

        def post(route, data=b"", expected=200):
            request = Request(base + route, data=data, method="POST")
            try:
                with urlopen(request, timeout=75 if check_timeout else 5) as response:
                    assert response.status == expected
                    return response.read()
            except HTTPError as error:
                assert error.code == expected, (error.code, expected)

        def offer_payload(selection):
            files = {f"f{index}": dict(id=f"f{index}", fileName=name, size=size,
                                     fileType="application/octet-stream")
                     for index, (name, size) in enumerate(selection, 1)}
            return json.dumps(dict(info=identity, files=files)).encode()

        def prepare(name, size, expected=200):
            data = post("prepare-upload", offer_payload([(name, size)]), expected)
            if expected != 200:
                return None
            reply = json.loads(data)
            return dict(sessionId=reply["sessionId"], fileId="f1", token=reply["files"]["f1"])

        assert json.loads(post("register", json.dumps(identity).encode()))["alias"] == "Arcus probe"
        for unsafe in ["../outside.bin", "..\\outside.bin", "/etc/passwd", "..", ".", "",
                       "line\nbreak.txt", "nul\x00.txt", "rtl\u202egnp.exe", "x" * 221]:
            prepare(unsafe, 100, expected=400)
        assert not (directory / "outside.bin").exists()
        print("Nombres de archivo peligrosos rechazados con HTTP 400", flush=True)
        prepare("rejected.bin", 100, expected=403)
        print("Recepción rechazada con HTTP 403", flush=True)
        if check_timeout:
            started = time.monotonic()
            prepare("approval-timeout.bin", 100, expected=403)
            assert 59 <= time.monotonic() - started <= 67
            print("La oferta sin confirmar caducó a los 60 s", flush=True)

        def slot_is_busy():
            request = Request(base + "prepare-upload", data=offer_payload([("rejected.bin", 10)]), method="POST")
            try:
                with urlopen(request, timeout=3):
                    return False
            except HTTPError as error:
                assert error.code in (403, 409)
                return error.code == 409

        for name in ["approval-timeout.bin", "accepted-disconnect.bin"]:
            with socket.create_connection(address, timeout=2) as connection:
                body = offer_payload([(name, 10)])
                header = (f"POST {ROUTES}prepare-upload HTTP/1.1\r\nHost: localhost\r\n"
                          f"Content-Length: {len(body)}\r\n\r\n")
                connection.sendall(header.encode() + body)
                until(slot_is_busy)
            until(lambda: not slot_is_busy())
            print(f"El receptor liberó de inmediato la oferta desconectada · {name}", flush=True)

        staging = received / ".Arcus.txt.part"
        staging.write_bytes(b"existing file")
        source = directory / "source"
        for size, name, resolved in [
            (1024, "Arcus.txt", "Arcus.txt"),
            (10 * 1024**2, "测试 文件.pdf", "测试 文件.pdf"),
            (100 * 1024**2, "large.bin", "large.bin"),
            (1024, "Arcus.txt", "Arcus (1).txt"),
            (0, "empty.bin", "empty.bin"),
        ]:
            with source.open("wb") as stream:
                for offset in range(0, size, 256 * 1024):
                    stream.write(os.urandom(min(size - offset, 256 * 1024)))
            upload = "upload?" + urlencode(prepare(name, size))
            subprocess.run(["curl", "--silent", "--show-error", "--fail", "--max-time", "20",
                            "--data-binary", f"@{source}", base + upload], check=True)
            saved = received / resolved
            assert saved.stat().st_size == size and digest(saved) == digest(source)
            print(f"{size:,} bytes, SHA-256 verificado · {resolved}", flush=True)
        assert staging.read_bytes() == b"existing file"
        assert not list((received / STAGING).glob("*.part"))
        print("Se preservó un temporal preexistente sin bloquear la recepción", flush=True)

        if large:
            large_file = directory / "gibibyte.bin"
            size = 1024**3
            with large_file.open("wb") as stream:
                stream.truncate(size)
                for offset in [0, size // 2, size - 4096]:
                    stream.seek(offset)
                    stream.write(os.urandom(4096))
            subprocess.run([binary, "send", str(port), large_file], check=True, timeout=180)
            saved = received / large_file.name
            assert saved.stat().st_size == size and digest(saved) == digest(large_file)
            print(f"{size:,} bytes, SHA-256 verificado · {large_file.name}", flush=True)

        sender_file = directory / "swift-client.bin"
        with sender_file.open("wb") as stream:
            for _ in range(8):
                stream.write(os.urandom(256 * 1024))
        subprocess.run([binary, "send", str(port), sender_file], check=True, timeout=10)
        assert digest(sender_file) == digest(received / sender_file.name)
        print("Envío desde el cliente Swift verificado por SHA-256", flush=True)
        batch = [directory / f"batch-{index:02}.txt" for index in range(30)]
        for index, file in enumerate(batch):
            file.write_bytes(bytes([index]) * index)
        subprocess.run([binary, "send", str(port), *batch], check=True, timeout=30)
        assert all(digest(received / file.name) == digest(file) for file in batch)
        post("prepare-upload", offer_payload([(f"overflow-{i}", 0) for i in range(31)]), expected=400)
        print("Lote de 30 archivos verificado; se rechazó un manifiesto de 31", flush=True)

        receipt_source = directory / "lost-receipt.txt"
        receipt_source.write_bytes(b"transfer already saved")
        verify_lost_receipt(binary, port, receipt_source, received)
        print("Respuesta final perdida: el emisor verificó el guardado sin duplicarlo", flush=True)

        for explicit in [False, True]:
            name = "cancelled.bin" if explicit else "interrupted.bin"
            parameters = prepare(name, 1048576)
            prepare("busy.txt", 10, expected=409)
            post("upload?" + urlencode({**parameters, "token": "incorrect"}), expected=403)
            partials = lambda: list((received / STAGING).glob("*.part"))
            route = ROUTES + "upload?" + urlencode(parameters)
            with socket.create_connection(address, timeout=2) as connection:
                head = f"POST {route} HTTP/1.1\r\nHost: localhost\r\nContent-Length: 1048576\r\n\r\n"
                connection.sendall(head.encode() + b"a" * 1024)
                until(partials)
                if explicit:
                    post("cancel?" + urlencode({"sessionId": parameters["sessionId"]}))
            until(lambda: not partials())
            assert not (received / name).exists()
            print(f"Limpieza del temporal verificada · {name}", flush=True)

        params = prepare("interrupted-by-crash.bin", 1048576)
        route = ROUTES + "upload?" + urlencode(params)
        with socket.create_connection(address, timeout=2) as connection:
            header = f"POST {route} HTTP/1.1\r\nHost: localhost\r\nContent-Length: 1048576\r\n\r\n"
            connection.sendall(header.encode() + b"c" * 1024)
            until(lambda: len(list((received / STAGING).glob("*.part"))) == 1)
            probe.kill()
            probe.wait(timeout=5)
        assert list((received / STAGING).glob("*.part"))
        port = available_port()
        address = ("127.0.0.1", port)
        probe = subprocess.Popen([binary, "receive", str(port), received])
        until(listening)
        assert not list((received / STAGING).glob("*.part"))
        assert staging.read_bytes() == b"existing file"
        assert (received / "Arcus.txt").exists()
        print("Arranque tras cierre forzado: temporal de Arcus retirado y archivos previos conservados", flush=True)
    finally:
        probe.terminate()
        probe.wait(timeout=5)


def verify_clipboard(binary, directory):
    port = available_port()
    probe = subprocess.Popen([binary, "clipboard", str(port), directory])
    connection = None

    def connect():
        nonlocal connection
        assert probe.poll() is None
        try:
            connection = socket.create_connection(("127.0.0.1", port), timeout=2)
            return True
        except OSError:
            return False

    def frame(connection):
        with connection.makefile("rb") as stream:
            length = struct.unpack(">I", stream.read(4))[0]
            assert 0 < length <= 1024**2
            return json.loads(stream.read(length))

    try:
        until(connect)
        assert frame(connection)["type"] == "hello"
        messages = [
            dict(type="hello", fingerprint="a-probe", alias="Clip probe"),
            dict(type="clipboard", content="中文 English 😀",
                 hash=hashlib.sha256("中文 English 😀".encode()).hexdigest()[:16], timestamp=1),
        ]
        for message in messages:
            payload = json.dumps(message, ensure_ascii=False).encode()
            header = struct.pack(">I", len(payload))
            connection.sendall(header[:2])
            connection.sendall(header[2:] + payload[:5])
            connection.sendall(payload[5:])
        message = frame(connection)
        assert message["type"] == "clipboard"
        original = "中文\n😀" * 135_000
        shortened = message["content"]
        assert len(shortened) < len(original) and original.startswith(shortened)
        assert hashlib.sha256(shortened.encode()).hexdigest()[:16] == message["hash"]
        connection.settimeout(1)
        assert connection.recv(1) == b"", "The clipboard link to the old address should close"
        assert probe.wait(timeout=5) == 0
        print("Portapapeles TCP verificado · Unicode, tramas fragmentadas y límite de 1 MB", flush=True)
    finally:
        if connection is not None:
            connection.close()
        if probe.poll() is None:
            probe.terminate()
            probe.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-timeout", action="store_true", help="Also verify the 60-second approval timeout")
    parser.add_argument("--large", action="store_true", help="Also stream and hash a 1 GiB file")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="arcus-test-") as temp:
        directory = Path(temp)
        binary = directory / "arcus-probe"
        sources = [MAC / "Network" / f"{name}.swift" for name in
                   ["LocalSendProtocol", "MiniHTTPServer", "LocalSendReceiver", "LocalSendClient", "ClipboardChannel"]]
        sources.extend([MAC / "Services" / "FileStore.swift", Path(__file__).with_name("ReceiverProbe.swift")])
        subprocess.run(["swiftc", "-swift-version", "6", "-strict-concurrency=complete", *sources, "-o", binary],
                       check=True)
        verify(binary, directory, args.check_timeout, args.large)
        verify_clipboard(binary, directory)


if __name__ == "__main__":
    main()
