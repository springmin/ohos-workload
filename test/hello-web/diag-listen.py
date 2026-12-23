#!/usr/bin/env python3
"""Receive the hello-web DiagClient stream and save the createdump file.

The app connects out to port 5090 at startup, sends a status JSON line, runs
createdump for its own parent process, sends a dump JSON line, then streams
`DUMP <length>\\n` followed by the dump bytes.
"""
import argparse
import json
import os
import socket
import subprocess
import sys
import time


def parse_args():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=5090)
    parser.add_argument("--out", default="/tmp/opencode/hello-web.dmp")
    parser.add_argument("--timeout", type=int, default=300)
    parser.add_argument("--bundle", default="demo.example.com")
    parser.add_argument("--no-start", action="store_true",
                        help="do not start the app; the caller starts it")
    parser.add_argument("--expect-missing", action="store_true",
                        help="accept a dump message reporting createdump unavailable (AOT negative control)")
    return parser.parse_args()


def main():
    args = parse_args()

    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((args.host, args.port))
    server.listen(1)
    server.settimeout(180)
    print(f"listening on {args.host}:{args.port}", flush=True)

    if not args.no_start:
        subprocess.run(["hdc", "shell", "aa", "force-stop", args.bundle],
                       check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(1)
        result = subprocess.run(
            ["hdc", "shell", "aa", "start", "-a", "EntryAbility", "-b", args.bundle],
            check=False, capture_output=True, text=True)
        print("aa start:", result.stdout.strip() or result.stderr.strip(), flush=True)

    try:
        connection, address = server.accept()
    except socket.timeout:
        print("timeout waiting for the app diag connection", flush=True)
        return 1

    print("accepted from", address, flush=True)
    connection.settimeout(args.timeout)
    reader = connection.makefile("rb")
    saw_dump = False
    saw_missing_status = None
    try:
        while True:
            line = reader.readline()
            if not line:
                print("connection closed", flush=True)
                break
            text = line.decode("utf-8", "replace").strip()
            print("json:", text[:800], flush=True)
            try:
                message = json.loads(text)
            except json.JSONDecodeError:
                continue
            if message.get("type") != "dump":
                continue
            saw_dump = True
            if not message.get("exists"):
                if args.expect_missing:
                    saw_missing_status = message.get("status", "")
                    print("createdump unavailable:", saw_missing_status, flush=True)
                break
            header = reader.readline().decode("utf-8", "replace").strip()
            print("dump header:", header, flush=True)
            if not header.startswith("DUMP "):
                break
            length = int(header.split()[1])
            written = 0
            with open(args.out, "wb") as output:
                while written < length:
                    chunk = reader.read(min(1 << 20, length - written))
                    if not chunk:
                        break
                    output.write(chunk)
                    written += len(chunk)
            print("dump bytes:", written, "of", length, "->", args.out, flush=True)
            break
    finally:
        connection.close()
        server.close()

    if args.expect_missing:
        if saw_missing_status is not None:
            print("RESULT: createdump unavailable as expected: %s" % saw_missing_status,
                  flush=True)
            return 0
        print("RESULT: expected createdump unavailable, but the app did not report it missing",
              flush=True)
        return 1
    if saw_dump and os.path.exists(args.out) and os.path.getsize(args.out) > 0:
        print("RESULT: dump file size %d" % os.path.getsize(args.out), flush=True)
        return 0
    print("RESULT: no dump file", flush=True)
    return 1


if __name__ == "__main__":
    sys.exit(main())
