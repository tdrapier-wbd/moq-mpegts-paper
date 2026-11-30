#!/usr/bin/env python3
"""Auth-server proxy for T37 Part B: the apparatus, not the finding.

Sits between `moq-relay --auth-url` and a real `moq auth serve`. It forwards every
event (`connect`, `attach`, `revalidate`, `end`) to the reference server, logs it with
wall-clock and monotonic stamps (the phase source for a poll-based bound), and applies
a state file re-read on every request, so a decision lands at a known instant:

    {
      "deny":        ["affa"],            # key ids refused with a 403 on connect/attach/revalidate
      "unavailable": false,               # every event answered 503 (an outage)
      "revalidate":  {"*": 5, "pub": null, "affx": 0.5},
                                          # per key id ("*" = default): seconds written into the
                                          # grant; null removes the field; absent leaves the server's
      "expires_in":  {"*": 20},           # per key id: the grant's `expires` = admission + N s,
                                          # fixed at connect and reused on every re-check, never
                                          # later than the server's own
      "strip_expires": ["affx"]           # key ids whose grant loses `expires`
    }

The key id is read from the presented JWT's header (the `token` of the event, else the
`jwt` query parameter, else what the session's `connect` showed). No credential material is
logged: the JWT is reduced to its `kid`.
"""

import argparse
import base64
import json
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

STATE = LOG = BACKEND = None
T0 = time.monotonic()
KID_OF = {}  # session id or auth id -> kid
EXPIRES = {}  # session id or auth id -> absolute `expires` fixed at connect


def b64(s):
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def kid_from(req):
    jwt = None
    tok = req.get("token")
    if tok and tok.get("value"):
        try:
            jwt = b64(tok["value"]).decode()
        except Exception:
            jwt = None
    if jwt is None and req.get("query"):
        jwt = (parse_qs(req["query"]).get("jwt") or [None])[0]
    if jwt and jwt.count(".") == 2:
        try:
            return json.loads(b64(jwt.split(".")[0])).get("kid")
        except Exception:
            return None
    return None


def log(rec):
    rec["wall"] = time.time()
    rec["mono"] = round(time.monotonic() - T0, 4)
    with open(LOG, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(rec) + "\n")


def pick(table, kid):
    if not table:
        return (False, None)
    for k in (kid, "*"):
        if k in table:
            return (True, table[k])
    return (False, None)


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def reply(self, code, body=b"", ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        try:
            req = json.loads(raw)
            state = json.load(open(STATE, encoding="utf-8"))
        except Exception as exc:
            log({"event": "proxy-error", "err": str(exc)})
            return self.reply(500)
        ev = req.get("event")
        key = req.get("auth") or req.get("id")
        kid = kid_from(req) or KID_OF.get(key) or KID_OF.get(req.get("id"))
        if kid:
            KID_OF[key] = kid
        rec = {"event": ev, "session": req.get("id"), "auth": req.get("auth"), "kid": kid,
               "path": req.get("path")}
        if ev == "end":
            rec["reason"] = req.get("reason")
            rec["bytes"] = req.get("bytes")
        if state.get("unavailable"):
            rec["decision"] = "unavailable-503"
            log(rec)
            return self.reply(503)
        if ev != "end" and kid in (state.get("deny") or []):
            rec["decision"] = "denied-403"
            log(rec)
            return self.reply(403, b'{"reason":"forbidden"}')
        try:
            r = urllib.request.Request(BACKEND, data=raw, method="POST",
                                       headers={"Content-Type": "application/json"})
            with urllib.request.urlopen(r, timeout=8) as resp:
                code, body = resp.status, resp.read()
        except urllib.error.HTTPError as exc:
            code, body = exc.code, exc.read()
        except Exception as exc:
            rec.update(decision="backend-unreachable", err=str(exc))
            log(rec)
            return self.reply(502)
        rec["backend"] = code
        if ev != "end" and 200 <= code < 300 and body:
            try:
                grant = json.loads(body)
                rec["server_grant"] = {k: grant.get(k) for k in ("expires", "revalidate", "root")}
                has, val = pick(state.get("revalidate"), kid)
                if has:
                    if val is None:
                        grant.pop("revalidate", None)
                    else:
                        grant["revalidate"] = val
                has, val = pick(state.get("expires_in"), kid)
                if has and val is not None:
                    if key not in EXPIRES:
                        EXPIRES[key] = int(time.time() + val)
                    grant["expires"] = min(grant.get("expires", EXPIRES[key]), EXPIRES[key])
                if kid in (state.get("strip_expires") or []):
                    grant.pop("expires", None)
                body = json.dumps(grant).encode()
                rec["sent_grant"] = {k: grant.get(k) for k in ("expires", "revalidate")}
                rec["decision"] = "granted"
            except Exception as exc:
                rec["decision"] = "grant-parse-error"
                rec["err"] = str(exc)
        else:
            rec["decision"] = f"backend-{code}"
        log(rec)
        self.reply(code, body)


def main():
    global STATE, LOG, BACKEND
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--backend", required=True)
    ap.add_argument("--state", required=True)
    ap.add_argument("--log", required=True)
    a = ap.parse_args()
    STATE, LOG, BACKEND = a.state, a.log, a.backend
    ThreadingHTTPServer(("127.0.0.1", a.port), H).serve_forever()


if __name__ == "__main__":
    main()
