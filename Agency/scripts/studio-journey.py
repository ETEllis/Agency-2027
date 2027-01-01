#!/usr/bin/env python3
"""Two isolated local offices, a real on-host model and a synthetic voice input.
Creates no provider accounts. No external sending, installation or publication.
Use --review-model only for a second model on the same loopback server.
All approvals here apply to generated rehearsal data in temporary directories.
"""
from contextlib import ExitStack
import argparse
import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
from tempfile import TemporaryDirectory
import time
import urllib.request
import urllib.parse

def stamp(action,**data):
    print(json.dumps({"time":time.time(),"event":action,**data}),flush=True)

class Office:
    def __init__(self, binary, folder):
        self.binary=binary
        self.folder=folder
        self.proc=None
        with socket.socket() as test:
            test.bind(("127.0.0.1",0))
            self.addr="127.0.0.1:"+str(test.getsockname()[1])
        self.origin="http://"+self.addr
    def start(self):
        self.proc=subprocess.Popen([self.binary,"studio","serve","--listen",self.addr,"--home",self.folder],
            stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        for attempt in range(120):
            if self.proc.poll() is not None:raise RuntimeError("office exited")
            try:
                self.key=(self.folder/"owner.token").read_text().strip()
                self.get("me")
                return self
            except OSError:time.sleep(.1)
        raise RuntimeError("office failed to start")
    def stop(self):
        if self.proc is not None and self.proc.poll() is None:
            self.proc.terminate()
            self.proc.wait(timeout=10)
    def request(self,path,body=None,key=None):
        binary=isinstance(body,bytes)
        if body is not None and not binary:body=json.dumps(body).encode()
        r=urllib.request.Request(self.origin+"/api/"+path,data=body,headers={
            "Authorization":"Bearer "+(key or self.key),
            "Content-Type":"audio/wav" if binary else "application/json"})
        return urllib.request.urlopen(r,timeout=180)
    def get(self,path,body=None,key=None):
        with self.request(path,body,key) as f:return json.load(f)
    def do(self,kind,/,**fields):
        return self.get("action",dict(action=kind,**fields))
    def sync(self,room,b):
        env={**os.environ,"AGENCY_PEER_TOKEN":b.key,"AGENCY_STUDIO_TOKEN":self.key}
        subprocess.run([self.binary,"studio","--url",self.origin,"sync",room,"--peer",b.origin,
            "--expect-node",b.get("exchange")["node"]],env=env,check=True,stdout=subprocess.DEVNULL)
    def observe(self,job,test,key=None):
        until=time.monotonic()+240
        while time.monotonic()<until:
            state=self.get("state",key=key)
            info=next(j for j in state["jobs"] if j["id"]==job)
            if info["status"]=="failed":raise RuntimeError(info["result"])
            if test(info):return info
            time.sleep(.15)
        raise RuntimeError("timed out at "+info["status"])
    def speech(self,words,voice):
        with self.request("voice/speak",{"voice":voice,"text":words}) as f:
            audio=f.read()
        if not audio.startswith(b"RIFF"):raise RuntimeError("no local waveform")
        result=self.get("voice/transcribe?provider=local",audio)
        stamp("synthetic-speech",utterance=result["text"],recognitionMs=result["latencyMs"])
        return result["text"]

def events(f):
    for line in f:
        if line.startswith(b"data: "):
            event=json.loads(line[6:])
            if event["kind"]=="error":raise RuntimeError(event["text"])
            yield event

def main(opts):
    u=urllib.parse.urlparse(opts.endpoint)
    if u.scheme!="http" or u.hostname not in ["127.0.0.1","::1"] or u.username or u.password or u.query or u.fragment:raise SystemExit("Select a loopback HTTP endpoint")
    if not opts.voice.startswith("local:"):raise SystemExit("Use a local synthetic voice")
    if any("cloud" in value.lower() for value in (opts.model,opts.review_model or "")):raise SystemExit("Local models only")
    exe=str(Path(opts.binary).resolve())
    with TemporaryDirectory(prefix="agency-story-") as tmp, ExitStack() as stack:
        a,b=(Office(exe,Path(tmp)/d) for d in ("source","destination"))
        for o in (a,b):
            stack.callback(o.stop)
            o.start()
            for k,v in [("fast",opts.model),("review",opts.review_model or opts.model)]:
                o.do("profile",profile={"id":k,"name":k,"provider":"compatible","model":v,"baseURL":opts.endpoint,"context":6144,"maxOutput":1536})
        stamp("test-boundary",input="synthesized",hosts="two independent loopback servers",physicalDevices=False,actors="test principals",models=[opts.model,opts.review_model or opts.model])
        room=a.do("room",name="Hat shop rehearsal",kind="project",preset="checkout")["id"]
        prompt=a.speech("Please check one tap checkout for a hat.",opts.voice)
        assert "hat" in prompt.lower()
        job=a.do("run",preset="checkout",brief=prompt,room=room,model="fast")["id"]
        a.do("pause",job=job)
        initial={"room":room,"job":job,"session":"director","fast":"fast","deep":"review","text":prompt}
        with a.request("voice/turn",initial) as f:
            for e in events(f):
                if e["kind"]=="delta":
                    a.get("voice/interrupt",{"room":room,"job":job,"session":"director","revision":e["revision"]})
                    stamp("interrupted-in-flight",revision=e["revision"],lane=e["lane"])
                    break
            else:raise RuntimeError("no streaming response to interrupt")
        change=a.speech("Choose the best single discount. Keep the original test.",opts.voice)
        assert "discount" in change.lower()
        initial.update(revision=1,text=change)
        with a.request("voice/turn",initial) as f:
            lanes={e["lane"] for e in events(f) if e["kind"]=="final"}
        assert lanes=={"fast","deep"}
        transcript=a.get("voice/transcript?room="+room+"&session=director")
        assert any(e["kind"]=="stale" and e["revision"]==1 for e in transcript["events"])
        stamp("two-lanes-reconciled",revision=transcript["revision"],lanes=sorted(lanes))
        a.do("revise",job=job,brief=prompt+" "+change)
        result=a.observe(job,lambda j:j["status"]=="done")
        recorded=a.get("state")
        assert any(e["job"]==job and e["kind"]=="failed" and e["progress"]==27 for e in recorded["events"])
        assert any(e["job"]==job and e["kind"]=="return" for e in recorded["events"])
        stamp("fixture-recovered",work=job,result=result["result"],artifacts=len(result["artifacts"]))
        # The owner explicitly shares a bounded receipt. Neither hidden prompts
        # nor the original room's raw file contents are forwarded to a new team.
        a.do("message",room=room,text="Verified checkout fixture. "+result["result"])
        campaign=a.do("run",room=room,preset="launch",model="fast",brief="Make a simple in-store notice about a test of the best single offer. Each contributor must supply just one short sentence, at most 25 words. No formatting, scene lists or repetition. This is a rehearsal, not a sale.")["id"]
        draft=a.observe(campaign,lambda j:j["step"]>=2)
        a.do("pause",job=campaign)
        a.do("switch",job=campaign,model="review")
        stamp("switched-profile",work=campaign,checkpoint=draft["step"],modelChanged=bool(opts.review_model and opts.review_model!=opts.model))
        a.sync(room,b)
        a.do("transfer",job=campaign,target=b.get("exchange")["node"])
        a.sync(room,b)
        a.stop()
        stamp("source-process-stopped")
        phone=b.do("pair",name="Read-only rehearsal client",rooms=[room])["token"]
        b.do("resume",job=campaign)
        done=b.observe(campaign,lambda j:j["status"]=="waiting",key=phone)
        assert {j["id"] for j in b.get("state",key=phone)["jobs"]}=={job,campaign}
        assert done["model"]=="review" and done["step"]==6
        stamp("second-host-produced",work=campaign,progress=done["progress"],client="separate guest token")
        a.start()
        a.sync(room,b)
        transfer=b.do("transfer",job=campaign,target=a.get("exchange")["node"])
        assert transfer["id"]==campaign
        b.sync(room,a)
        received=a.get("state")
        offer=next(d for d in received["decisions"] if d["job"]==campaign and d["status"]=="pending")
        if not any(e["job"]==campaign and e.get("tokens",0)>0 and e.get("model")=="review" for e in received["events"]):raise RuntimeError("No measured work on review profile")
        a.do("decide",id=offer["id"],approve=True,text="Synthetic test owner. Local rehearsal artifact only.")
        completed=a.observe(campaign,lambda j:j["status"]=="done")
        for art in completed["artifacts"]:
            with a.request("artifacts/"+art["id"]) as response:assert hashlib.sha256(response.read()).hexdigest()==art["sha256"]
        stamp("fixture-owner-accepted",verifiedArtifacts=len(completed["artifacts"]))
        saved=a.do("saveTeam",job=campaign,name="Reusable desk")
        copy=next(t for t in a.get("state")["presets"] if t["id"]==saved["id"])
        assert len(copy["roles"])==6 and "hat shop" not in json.dumps(copy).lower()
        assert all(not role["partners"][0]["model"] for role in copy["roles"])
        stamp("team-reused",roles=len(copy["roles"]),paths=len(copy["edges"]),privateContext=False)
        stamp("pass",publication=False)
if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--binary",default="./agency")
    p.add_argument("--endpoint",required=True,help="Local OpenAI-compatible URL ending in /v1")
    p.add_argument("--model",required=True)
    p.add_argument("--review-model")
    p.add_argument("--voice",default="local:default")
    main(p.parse_args())
