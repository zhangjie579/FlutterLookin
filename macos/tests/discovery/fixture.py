"""Local wire fixtures for discovery-tests; no phone or Xcode required."""
import argparse
import base64
import zlib
import json
import os
import plistlib
import socket
import struct
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


def read_exact(connection, count):
    data = b""
    while len(data) < count:
        chunk = connection.recv(count - len(data))
        if not chunk:
            raise EOFError("Connection closed during packet")
        data += chunk
    return data


def read_mux(connection):
    length, version, kind, tag = struct.unpack("<4I", read_exact(connection, 16))
    assert version == 1 and kind == 8 and tag == 1
    return plistlib.loads(read_exact(connection, length - 16))


def send_mux(connection, value):
    body = plistlib.dumps(value)
    packet = struct.pack("<4I", len(body) + 16, 1, 8, 1) + body
    # Split the header and body to exercise partial reads.
    connection.sendall(packet[:7])
    connection.sendall(packet[7:])


def mux_fixture(path, missing_name=False):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as server:
        server.bind(path)
        server.listen()
        server.settimeout(30)
        try:
            with server.accept()[0] as connection:
                assert read_mux(connection)["MessageType"] == "ListDevices"
                send_mux(connection, {"DeviceList": [{"DeviceID": 42, "Properties": {
                    "SerialNumber": "fixture-no-name" if missing_name else "fixture-phone", "ConnectionType": "USB",
                }}]})
            with server.accept()[0] as connection:
                connection.settimeout(10)
                request = read_mux(connection)
                assert request["MessageType"] == "Connect" and request["DeviceID"] == 42
                assert request["PortNumber"] == socket.htons(62078)
                send_mux(connection, {"MessageType": "Result", "Number": 0})
                for key, value in [("DeviceName", "测试手机"), ("ProductType", "iPhone15,2"), ("ProductVersion", "18.5")]:
                    length, = struct.unpack(">I", read_exact(connection, 4))
                    request = plistlib.loads(read_exact(connection, length))
                    assert request["Request"] == "GetValue" and request["Key"] == key
                    response = {"Request": "GetValue", "Value": value}
                    if missing_name and key == "DeviceName":
                        response = {"Request": "GetValue", "Error": "MissingValue"}
                    body = plistlib.dumps(response)
                    connection.sendall(struct.pack(">I", len(body)) + body)
        finally:
            os.unlink(path)
    print("PASS: mux and lockdownd requests validated", flush=True)


def pixel_png():
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(b"\x00\xff\xff\xff\xff"))
    png += chunk(b"IEND", b"")
    return base64.b64encode(png).decode()


def adb_fixture(arguments):
    if arguments == ["devices", "-l"]:
        print("List of devices attached\nfixture-android device usb:1-1 model:Pixel_8")
        return
    assert arguments[:2] == ["-s", "fixture-android"], arguments
    arguments = arguments[2:]
    if arguments == ["shell", "getprop"]:
        print("[ro.build.version.release]: [15]")
    elif arguments == ["shell", "settings", "get", "global", "device_name"]:
        print("测试 Android")
    elif arguments == ["shell", "dumpsys", "activity", "activities"]:
        print("topResumedActivity=ActivityRecord{123 com.other.foreground/.MainActivity}")
    elif arguments[:2] == ["shell", "pidof"]:
        print("456")
    elif arguments == ["shell", "ps", "-A", "-o", "PID,NAME"]:
        print("PID NAME\n123 com.example.serving\n456 com.other.foreground")
    elif arguments[:3] == ["shell", "pm", "path"]:
        assert arguments[3] == "com.example.serving", arguments
        print("package:/data/app/fixture/base.apk")
    elif arguments[0] == "pull":
        assert arguments[1] == "/data/app/fixture/base.apk"
        Path(arguments[2]).write_bytes(b"fixture-apk")
    elif arguments[0] == "logcat":
        print("I/flutter : FlutterLookin • http://127.0.0.1:" + os.environ["FLUTTERLOOKIN_FIXTURE_PORT"] + "/release_test/")
    elif arguments[0] == "forward":
        if "--remove" not in arguments:
            print(os.environ["FLUTTERLOOKIN_FIXTURE_PORT"])
    else:
        raise AssertionError(arguments)


def aapt_fixture(arguments):
    assert arguments[:2] == ["dump", "badging"], arguments
    assert Path(arguments[2]).read_bytes() == b"fixture-apk"
    print("application-label:'测试 App'")


def sdk_fixture(folder):
    module_folder = str(Path(__file__).resolve().parent)
    for relative, function in [("platform-tools/adb", "adb_fixture"), ("build-tools/99.0.0/aapt", "aapt_fixture")]:
        script = Path(folder) / relative
        script.parent.mkdir(parents=True, exist_ok=True)
        script.write_text("#!/usr/bin/env python3\nimport sys\nsys.path.insert(0, " + repr(module_folder) + ")\nfrom fixture import " + function + "\n" + function + "(sys.argv[1:])\n")
        script.chmod(0o755)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/release_test/info":
            value = {"service": "FlutterLookin", "platform": "android" if os.environ.get("FLUTTERLOOKIN_FIXTURE_ANDROID") else "ios",
                     "pid": 123 if os.environ.get("FLUTTERLOOKIN_FIXTURE_ANDROID") else os.getpid()}
        elif self.path == "/release_test/snapshot":
            value = {"width": 390, "height": 844, "image": pixel_png(), "nodes": [
                {"name": "FixtureRoot", "parent": -1, "rect": [0, 0, 390, 844]}]}
        else:
            self.send_error(404)
            return
        body = json.dumps(value).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["mux", "mux-no-name", "http", "android-sdk"])
    parser.add_argument("path", help="socket path, or file to receive HTTP port")
    arguments = parser.parse_args()
    if arguments.mode == "android-sdk":
        sdk_fixture(arguments.path)
    elif arguments.mode.startswith("mux"):
        mux_fixture(arguments.path, missing_name=arguments.mode == "mux-no-name")
    else:
        with HTTPServer(("127.0.0.1", 0), Handler) as server:
            Path(arguments.path).write_text(str(server.server_port))
            server.serve_forever()
