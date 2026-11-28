"""Ephemeral TLS peer for the simulator's actual URLSession. Contains only a synthetic enrollment."""
import hashlib
import hmac
import http.server
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import ssl
import subprocess
import sys
import time

directory = Path(sys.argv[1])
addresses = re.findall(r"\binet (\d+\.\d+\.\d+\.\d+)", subprocess.check_output(["ifconfig", "-a"], text=True))
networks = [ipaddress.ip_network(s) for s in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")]
address = next(a for a in addresses if any(ipaddress.ip_address(a) in n for n in networks))
cert, key = directory / "cert.pem", directory / "key.pem"
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes", "-days", "1",
                "-subj", "/CN=SplitSlip local", "-keyout", str(key), "-out", str(cert)],
               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
pin = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()
token = secrets.token_hex(32)
claim = None


def proof(role):
    fingerprint = hashlib.sha256(claim.encode()).hexdigest()
    return hmac.new(b"31400112233", f"SplitSlip-v2|{role}|{pin}|{fingerprint}".encode(), hashlib.sha256).hexdigest()


class Peer(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/v1/pair/window":
            self.reply(200, {"open": True})
        elif self.path == "/health" and self.headers.get("Authorization") == "Bearer " + token:
            self.reply(200, {"service": "splitslip", "version": 1})
        else:
            self.reply(401, {})

    def do_POST(self):
        global claim
        fields = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.headers.get("Authorization"):
            return self.reply(403, {})
        if self.path == "/v1/pair/register" and fields.get("tag") == "314":
            claim = fields["claim"]
            return self.reply(200, {"expires": int(time.time()*1000)+600000})
        if self.path == "/v1/pair/exchange" and claim and fields.get("claim") == claim:
            if not fields.get("proof"):
                return self.reply(200, {"state": "verify", "proof": proof("fish")})
            if hmac.compare_digest(fields["proof"], proof("phone")):
                return self.reply(200, {"state": "paired", "token": token})
        self.reply(403, {})


server = http.server.ThreadingHTTPServer((address, 0), Peer)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(cert, key)
server.socket = context.wrap_socket(server.socket, server_side=True)
with (directory / "environment").open("w") as out:
    out.write(f"TEST_RUNNER_FISH_TEST_ORIGIN=https://{address}:{server.server_port}\nTEST_RUNNER_FISH_TEST_PIN={pin}\n")
os.chmod(directory / "environment", 0o600)
server.serve_forever()
