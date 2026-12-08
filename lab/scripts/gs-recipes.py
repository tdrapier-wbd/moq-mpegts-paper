#!/usr/bin/env python3
"""Run docs/getting-started.md's recipes as written, in /tmp/gs, behind a stand-in live feed (feed120.ts).

Arms: moq-ip hls-ip moq-file hls-file. Keep the commands below identical to the document's."""
import os, signal, subprocess, sys, time

GS = "/tmp/gs"
ENV = dict(os.environ, PATH=os.path.expanduser("~/gs-tools-022/bin") + ":" + os.path.expanduser("~/gs-tools/bin")
           + ":/opt/homebrew/bin:" + os.environ["PATH"])
MOQ = "moq --connect https://localhost:4443/anon --connect-tls-insecure"

FEED = "tsp -I file feed120.ts -P regulate --pcr-synchronous -O ip 127.0.0.1:5000"
RELAY = "moq-relay --listen '[::]:4443' --listen-tls-generate localhost --auth-public anon"
CHECK = "tsp -I ip 5002 -P until --seconds 15 -O file out.ts"
GRADE = "tsp -I file out.ts -P continuity -P pcrverify --absolute --jitter-max 13 -O drop"
SUB = f"{MOQ} export --broadcast demo ts --passthrough --delay 2s | tsp --realtime --initial-input-packets 7 -O ip 127.0.0.1:5002"
SUB_FILE = f"{MOQ} export --broadcast demo ts --passthrough --delay 2s > received.ts"
PUB = f"tsp -I ip 5000 -O file | {MOQ} import --broadcast demo ts --passthrough"
ORIGIN = "mkdir -p hls && cd hls && python3 -m http.server 8090 --bind 127.0.0.1"
PACKAGER = "tsp -I ip 5000 -O hls hls/seg.ts --playlist hls/index.m3u8 --duration 2 --live 6"
RECV = "tsp -I hls --live http://127.0.0.1:8090/index.m3u8 -O file | mpegts-pacer 127.0.0.1:5002 auto"
RECV_FILE = "tsp -I hls --live http://127.0.0.1:8090/index.m3u8 -O file > received.ts"


def start(cmd, log):
    return subprocess.Popen(cmd, shell=True, cwd=GS, env=ENV, start_new_session=True,
                            stdout=open(f"{GS}/{log}.out", "w"), stderr=open(f"{GS}/{log}.err", "w"))


def stop(procs):
    for sig in (signal.SIGINT, signal.SIGKILL):
        for p in procs:
            try:
                os.killpg(p.pid, sig)
            except OSError:
                pass
        time.sleep(1.5)


def arm(lane, mode):
    subprocess.run("rm -rf hls received.ts", shell=True, cwd=GS)
    procs = [start(FEED, "feed")]
    time.sleep(2)
    check = None
    if lane == "moq":
        procs.append(start(RELAY, "relay")); time.sleep(2)
        if mode == "ip":
            check = start(CHECK, "check"); procs.append(check); time.sleep(0.5)
        procs.append(start(SUB if mode == "ip" else SUB_FILE, "sub")); time.sleep(1)
        procs.append(start(PUB, "pub"))
    else:
        procs.append(start(ORIGIN, "origin")); time.sleep(1)
        if mode == "ip":
            check = start(CHECK, "check"); procs.append(check); time.sleep(0.5)
        procs.append(start(PACKAGER, "packager"))
        while not os.path.exists(f"{GS}/hls/index.m3u8"):
            time.sleep(0.2)
        time.sleep(3)
        procs.append(start(RECV if mode == "ip" else RECV_FILE, "recv"))
    if check:
        try:
            check.wait(timeout=90)
        except subprocess.TimeoutExpired:
            print("CHECK TIMEOUT")
    else:
        time.sleep(25)
    stop(procs)
    print(f"== {lane}-{mode}")
    if check:
        print("check exit", check.returncode)
        print(open(f"{GS}/check.err").read()[-500:])
        print(subprocess.run(GRADE, shell=True, cwd=GS, env=ENV, capture_output=True, text=True).stderr[-800:])
    else:
        n = os.path.getsize(f"{GS}/received.ts")
        print("received.ts", n, "bytes", n % 188, "mod 188")
        print(subprocess.run("tsp -I file received.ts -P continuity -P pcrverify --absolute --jitter-max 13 -O drop",
                             shell=True, cwd=GS, env=ENV, capture_output=True, text=True).stderr[-1500:])
    for f in ("sub", "pub", "recv", "packager", "relay"):
        p = f"{GS}/{f}.err"
        if os.path.exists(p):
            tail = open(p).read().strip().splitlines()[-3:]
            if tail:
                print(f"-- {f}.err:", *tail, sep="\n   ")


if __name__ == "__main__":
    for a in sys.argv[1:]:
        arm(*a.split("-"))
