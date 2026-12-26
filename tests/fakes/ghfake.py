#!/usr/bin/env python3
# Tiny fake of the GitHub endpoints the front door uses. It is NOT GitHub. Test use only.
# Usage: ghfake.py <port>
import json, re, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs, unquote
LOCK = threading.Lock()
def form(name,squad="payments",lang="Go",wl="Web service",aws="None"):
    return f"### Service name\n\n{name}\n\n### Squad\n\n{squad}\n\n### Language\n\n{lang}\n\n### Workload type\n\n{wl}\n\n### AWS needs\n\n{aws}"
def issue(body,assoc="MEMBER",labels=("new-service",),state="open",login="aamir"):
    return {"body":body,"author_association":assoc,"labels":[{"name":l} for l in labels],"state":state,"user":{"login":login}}
S = {"issues":{1:issue(form("orders")),2:issue(form("stranger"),assoc="NONE"),3:issue(form("Bad_Name!`@everyone")),
   4:issue(form("nolabel"),labels=()),5:issue(form("worker1",wl="Worker")),6:issue(form("search",aws="S3 bucket")),
   7:issue(form("billing")),8:issue(form("traefik")),9:issue(form("invoices"))},"comments":{},
   "refs": {"heads/main": "a"*40}, "files": {}, "pulls": [], "calls": []}
for _f in ("services/whoami/dev/values.yaml","services/whoami/prod/values.yaml","services/halflive/dev/values.yaml"):
    S["files"][("main",_f)] = "x"
class H(BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def send(self, code, obj=None):
        b = json.dumps(obj if obj is not None else {}).encode()
        self.send_response(code); self.send_header("Content-Type","application/json"); self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b)
    def handle_any(self, method):
        u = urlparse(self.path); q = parse_qs(u.query); p = unquote(u.path)
        n = int(self.headers.get("Content-Length") or 0); body = json.loads(self.rfile.read(n)) if n else {}
        assert self.headers.get("Authorization","").startswith("Bearer "), "no token"
        with LOCK:
            S["calls"].append(f"{method} {p}")
            m = re.match(r"/repos/[^/]+/[^/]+/(.*)", p); r = m.group(1)
            mi = re.match(r"issues/(\d+)(/comments)?$", r)
            if mi:
                n = int(mi.group(1))
                if method=="GET" and not mi.group(2):
                    return self.send(200,S["issues"][n]) if n in S["issues"] else self.send(404,{})
                if method=="POST" and mi.group(2):
                    S["comments"].setdefault(n,[]).append(body["body"]); return self.send(201,{})
            if method=="GET" and r=="_comments":
                return self.send(200,S["comments"])
            if method=="GET" and r.startswith("git/ref/"):
                k = r[len("git/ref/"):]
                return self.send(200,{"object":{"sha":S["refs"][k]}}) if k in S["refs"] else self.send(404,{"message":"Not Found"})
            if method=="POST" and r=="git/refs":
                S["refs"][body["ref"].replace("refs/","",1)] = body["sha"]; return self.send(201,{})
            if r.startswith("contents/"):
                path = r[len("contents/"):]
                if method=="GET":
                    ref = q.get("ref",["main"])[0]
                    return self.send(200,{"x":1}) if (ref,path) in S["files"] else self.send(404,{"message":"Not Found"})
                if method=="PUT":
                    S["files"][(body["branch"],path)] = body["content"]; return self.send(201,{})
            if method=="GET" and r=="pulls":
                head = q["head"][0].split(":",1)[1]
                return self.send(200,[x for x in S["pulls"] if x["head"]==head and x["state"]=="open"])
            if method=="POST" and r=="pulls":
                x = {"head":body["head"],"state":"open","html_url":f"https://example.test/pull/{len(S['pulls'])+1}","title":body["title"]}
                S["pulls"].append(x); return self.send(201,x)
            if method=="GET" and r=="_state":
                return self.send(200,{"pulls":len(S["pulls"]),"branches":[k for k in S["refs"] if k!="heads/main"],"files":[f"{b}:{pp}" for (b,pp) in S["files"] if b!="main"],"contents":{f"{b}:{pp}":c for (b,pp),c in S["files"].items() if b!="main"},"calls":S["calls"]})
            self.send(404,{"message":"unhandled "+method+" "+p})
    def do_GET(self): self.handle_any("GET")
    def do_POST(self): self.handle_any("POST")
    def do_PUT(self): self.handle_any("PUT")
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
