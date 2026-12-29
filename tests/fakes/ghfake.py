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
   4:issue(form("nolabel"),labels=()),5:issue(form("worker1",wl="Scheduled job")),6:issue(form("search",aws="S3 bucket")),
   7:issue(form("billing")),8:issue(form("traefik")),9:issue(form("invoices")),
   10:issue(form("vault",aws="S3 bucket")),11:issue(form("plain",aws="No AWS resources")),12:issue(form("pyplain",lang="Python",aws="No AWS resources")),13:issue(form("rustplain",lang="Rust",aws="No AWS resources")),14:issue(form("bgjob",wl="Worker",aws="No AWS resources"))},"comments":{},
   "refs": {"heads/main": "a"*40, "heads/develop": "b"*40}, "files": {}, "pulls": [], "calls": [],
   # repositories that already exist: the template, one that is not from the template, and the platform repos
   "repos": {"service-template-go": {"is_template": True}, "golden-path-python-template": {"is_template": True}, "foreign": {}, "golden-path": {}, "golden-path-gitops": {}}}
for _f in ("services/whoami/dev/values.yaml","services/whoami/prod/values.yaml","services/halflive/dev/values.yaml"):
    S["files"][("main",_f)] = "x"
# a service whose dev Terraform is already on develop
import base64 as _b64
S["files"][("develop","terraform/services/tfdone/dev/main.tf")] = _b64.b64encode(b'module "service_s3" { source = "../../../modules/service-s3" }\n').decode()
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
            m = re.match(r"/repos/[^/]+/([^/]+)(?:/(.*))?$", p); repo = m.group(1); r = m.group(2) or ""
            if r == "" and method == "GET":
                if repo in S["repos"]:
                    x = {"name": repo, "is_template": bool(S["repos"][repo].get("is_template"))}
                    if S["repos"][repo].get("template"): x["template_repository"] = {"name": S["repos"][repo]["template"]}
                    return self.send(200, x)
                return self.send(404, {"message": "Not Found"})
            if r == "generate" and method == "POST":
                if not S["repos"].get(repo, {}).get("is_template"): return self.send(404, {"message": "Not Found"})
                if body["name"] in S["repos"]: return self.send(422, {"message": "name already exists"})
                if repo == "golden-path-python-template":
                    _files = {"README.md": "# Golden Path Python Service Template\n\ndocker build -t service-template-python:local .\n",
                              "app.py": "# service-template-python\nprint('hello')\n", "test_app.py": "def test_ok():\n    assert True\n",
                              ".gitignore": "__pycache__/\n", ".dockerignore": ".git\n"}
                else:
                    _files = {"go.mod": "module service-template-go\n\ngo 1.27.4\n", ".gitignore": "# binaries\n/service-template-go\n",
                              ".dockerignore": "/service-template-go\n", "README.md": "# Golden Path Go Service Template\n\ndocker build -t service-template-go:local .\n"}
                S["repos"][body["name"]] = {"template": repo, "private": body.get("private"), "polls": 1, "files": _files, "shas": {}}
                return self.send(201, {"name": body["name"]})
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
            if r.startswith("contents/") and S["repos"].get(repo, {}).get("template"):
                R = S["repos"][repo]; path = r[len("contents/"):]
                if method == "GET":
                    if R["polls"] > 0:
                        R["polls"] -= 1; return self.send(404, {"message": "Not Found"})
                    if path not in R["files"]: return self.send(404, {"message": "Not Found"})
                    import base64
                    return self.send(200, {"sha": R["shas"].setdefault(path, "sha0"), "encoding": "base64",
                                           "content": base64.encodebytes(R["files"][path].encode()).decode()})
                if method == "PUT":
                    import base64
                    if path not in R["files"] or body.get("sha") != R["shas"].get(path, "sha0"): return self.send(409, {"message": "sha does not match"})
                    R["files"][path] = base64.b64decode(body["content"]).decode(); R["shas"][path] = "sha" + str(len(S["calls"]))
                    return self.send(200, {})
            if r.startswith("contents/"):
                path = r[len("contents/"):]
                if method=="GET":
                    ref = q.get("ref",["main"])[0]
                    return self.send(200,{"x":1,"content":S["files"][(ref,path)]}) if (ref,path) in S["files"] else self.send(404,{"message":"Not Found"})
                if method=="PUT":
                    S["files"][(body["branch"],path)] = body["content"]; return self.send(201,{})
            if method=="GET" and r=="pulls":
                head = q["head"][0].split(":",1)[1]
                return self.send(200,[x for x in S["pulls"] if x["head"]==head and x["state"]=="open"])
            if method=="POST" and r=="pulls":
                x = {"head":body["head"],"base":body.get("base"),"state":"open","html_url":f"https://example.test/pull/{len(S['pulls'])+1}","title":body["title"]}
                S["pulls"].append(x); return self.send(201,x)
            if method=="GET" and r=="_state":
                return self.send(200,{"pulls":len(S["pulls"]),"pull_heads":[x["head"] for x in S["pulls"]],"pull_bases":{x["head"]:x["base"] for x in S["pulls"]},
                  "repos":{k:{kk:vv for kk,vv in v.items() if kk not in ("shas","polls")} for k,v in S["repos"].items()},
                  "branches":[k for k in S["refs"] if k not in ("heads/main","heads/develop")],"files":[f"{b}:{pp}" for (b,pp) in S["files"] if b not in ("main","develop")],"contents":{f"{b}:{pp}":c for (b,pp),c in S["files"].items() if b not in ("main","develop")},"calls":S["calls"]})
            self.send(404,{"message":"unhandled "+method+" "+p})
    def do_GET(self): self.handle_any("GET")
    def do_POST(self): self.handle_any("POST")
    def do_PUT(self): self.handle_any("PUT")
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
