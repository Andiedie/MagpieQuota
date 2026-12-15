"""Run synthetic quota integration cases in process, with no live vendor or SSH calls."""
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import subprocess
import threading
from urllib.parse import parse_qs, urlsplit

start = datetime.now(timezone.utc).replace(microsecond=0)
def stamp(offset):
    return (start + timedelta(seconds=offset)).isoformat()

rows = [dict(provider=provider, user=f'fixture+{i}@example.org', plan='pro', readAt=stamp(-3600),
             windows=[dict(name='7 days', used=24+i, resetsAt=stamp(7200))],
             resets={'count':1,'each':[{'id':'unique-card-id', 'until':stamp(20000)}]})
        for i,provider in enumerate(['codex','codex','claude','second/codex','second/grok','second/hidden'])]
posted=[]
gets=[]
class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def reply(self,code,items):
        body=json.dumps({'data':items}).encode()
        self.send_response(code)
        self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(body)))
        if code==429:self.send_header('Retry-After','3600')
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        gets.append(self.path)
        assert self.path.endswith('/v1/magpie/quotas/cards?kept=1')
        if self.path.startswith('/offline/'):return self.reply(503,[])
        if self.path.startswith('/limited/'):return self.reply(200,rows)
        self.reply(200,rows[1:] if len(posted)>=12 else rows)
        # After verifying the first automatic refresh, the next GET reports only a cache timestamp.
        if len(posted)==9:
            rows[4].pop('readAt',None)
            rows[4]['asOf']=stamp(0)
    def do_POST(self):
        parsed=urlsplit(self.path)
        assert parsed.path.endswith('/v1/magpie/quotas/refresh')
        args=parse_qs(parsed.query)
        ix=next(i for i,r in enumerate(rows) if [r['provider']]==args['provider'] and [r['user']]==args['user'])
        posted.append(ix)
        if parsed.path.startswith('/limited/'):return self.reply(429,[])
        rows[ix]['readAt']=stamp(-3500+len(posted) if ix==4 and len(posted)<=8 else len(posted)-20)
        self.reply(200,[rows[ix]])

if __name__=='__main__':
    # Keep compiler time outside the deadline for the loopback requests.
    root = Path(__file__).resolve().parents[1]
    subprocess.run(['sh', 'Tests/run.sh', 'Integration', '--build-only'], check=True, cwd=root)
    with HTTPServer(('127.0.0.1',0),Handler) as http:
        thread=threading.Thread(target=http.serve_forever,daemon=True)
        thread.start()
        try:
            subprocess.run(['build/Integration', str(http.server_port)], check=True, timeout=110, cwd=root)
            assert posted[:1]==[0] and sorted(posted[1:3])==[0,1] and sorted(posted[3:8])==list(range(5))
            assert posted[8:10]==[4,4] and sorted(posted[10:12])==[0,1] and len(posted)==13
            assert sum('/offline/' in x for x in gets)==1
            assert sum('/limited/' in x for x in gets)==1
            assert len(gets)==18, len(gets)
            print('PASS observed request scopes and counts',len(gets),'GETs,',len(posted),'POSTs')
        finally:
            http.shutdown();thread.join()
