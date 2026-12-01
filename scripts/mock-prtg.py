#!/usr/bin/env python3
"""A tiny fake PRTG server used by the CI smoke test.

Usage: mock-prtg.py <port> <request-log>

Serves /api/table.json, /api/getstatus.htm and the action endpoints for the
API key "smoke-token", and appends every request path to the log file.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

PORT = int(sys.argv[1])
LOG = sys.argv[2]
TOKEN = "smoke-token"

SENSORS = [
    {
        "objid": 2058, "sensor": "Ping", "device": "core-sw-01", "group": "Network", "probe": "Local Probe",
        "status": "Down", "status_raw": 5,
        "message": '<div class="status">Timeout (code: PE018)</div><div class="moreicon"></div>',
        "message_raw": "Timeout (code: PE018)", "lastvalue": "No data", "priority": "****", "priority_raw": 4,
        "downtimesince": "12 m 5 s", "lastcheck": "01/12/2026 13:58:10 [4 s ago]", "parentid": 2057,
    },
    {
        "objid": 2101, "sensor": "SSL Certificate", "device": "www.example.com", "group": "Web",
        "probe": "Local Probe", "status": "Down", "status_raw": 5,
        "message_raw": "Certificate expires in 3 days", "lastvalue": "3 days", "priority_raw": 5,
        "downtimesince": "2 h 14 m",
    },
    {
        "objid": 2200, "sensor": "SNMP Traffic Port 24", "device": "core-sw-02", "group": "Network",
        "probe": "Remote Probe Milano", "status": "Down (Partial)", "status_raw": 14,
        "message_raw": "1 of 2 cluster nodes report Down", "lastvalue": "0 kbit/s", "priority_raw": 3,
        "downtimesince": "35 m",
    },
    {
        "objid": 3001, "sensor": "Disk Free C:", "device": "srv-file-01", "group": "Servers",
        "probe": "Local Probe", "status": "Warning", "status_raw": 4,
        "message_raw": "9 % free (warning limit 10 %)", "lastvalue": "9 %", "priority_raw": 3,
    },
    {
        "objid": 3002, "sensor": "CPU Load", "device": "srv-sql-01", "group": "Servers",
        "probe": "Local Probe", "status": "Warning", "status_raw": 4,
        "message_raw": "CPU load 91 %", "lastvalue": "91 %", "priority_raw": 4,
    },
    {
        "objid": 3100, "sensor": "Memory", "device": "srv-app-02", "group": "Servers",
        "probe": "Local Probe", "status": "Unusual", "status_raw": 10,
        "message_raw": "Unusual value compared to previous weeks", "lastvalue": "78 %", "priority_raw": 2,
    },
    {
        "objid": 4001, "sensor": "HTTP", "device": "intranet", "group": "Web", "probe": "Local Probe",
        "status": "Down (Acknowledged)", "status_raw": 13,
        "message_raw": "Acknowledged by admin: working on it", "priority_raw": 3, "downtimesince": "1 d 2 h",
    },
]

STATUS = {
    "Version": "25.1.104.1946+", "Alarms": "2", "PartialAlarms": "1", "AckAlarms": "1",
    "WarnSens": "2", "UnusualSens": "1", "UpSens": "312", "PausedSens": "4",
    "ReadOnlyUser": "false", "ReadOnlyAllowAcknowledge": "false", "IsAdminUser": "true",
}

ACTIONS = {"/api/acknowledgealarm.htm", "/api/pause.htm", "/api/pauseobjectfor.htm", "/api/scannow.htm"}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        query = parse_qs(url.query)
        with open(LOG, "a", encoding="utf-8") as log:
            log.write(self.path + "\n")

        if query.get("apitoken", [""])[0] != TOKEN:
            return self.reply(401, '<?xml version="1.0"?><prtg><error>Unauthorized</error></prtg>', "text/xml")
        if url.path == "/api/table.json":
            body = {"prtg-version": STATUS["Version"], "treesize": len(SENSORS), "sensors": SENSORS}
            return self.reply(200, json.dumps(body))
        if url.path == "/api/getstatus.htm":
            return self.reply(200, json.dumps(STATUS))
        if url.path in ACTIONS:
            return self.reply(200, "<HTML><BODY>OK</BODY></HTML>", "text/html")
        return self.reply(404, "not found", "text/plain")

    def reply(self, code, body, content_type="application/json"):
        data = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
