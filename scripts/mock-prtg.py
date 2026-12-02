#!/usr/bin/env python3
"""A tiny fake PRTG server used by the CI smoke test.

Usage: mock-prtg.py <port> <request-log>

Serves /api/table.json (sensors, probes, groups, devices, messages),
/api/getstatus.htm and the action endpoints for the API key "smoke-token",
and appends every request path to the log file.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

PORT = int(sys.argv[1])
LOG = sys.argv[2]
TOKEN = "smoke-token"

def up(objid, name, device, group, parent, value, probe="Local Probe"):
    return {
        "objid": objid, "sensor": name, "device": device, "group": group, "probe": probe,
        "status": "Up", "status_raw": 3, "message_raw": "OK", "lastvalue": value, "priority_raw": 3,
        "parentid": parent,
    }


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
        "downtimesince": "2 h 14 m", "parentid": 2100,
    },
    {
        "objid": 2200, "sensor": "SNMP Traffic Port 24", "device": "core-sw-02", "group": "Network",
        "probe": "Local Probe", "status": "Down (Partial)", "status_raw": 14,
        "message_raw": "1 of 2 cluster nodes report Down", "lastvalue": "0 kbit/s", "priority_raw": 3,
        "downtimesince": "35 m", "parentid": 2199,
    },
    {
        "objid": 3001, "sensor": "Disk Free C:", "device": "srv-file-01", "group": "Servers",
        "probe": "Local Probe", "status": "Warning", "status_raw": 4,
        "message_raw": "9 % free (warning limit 10 %)", "lastvalue": "9 %", "priority_raw": 3, "parentid": 3000,
    },
    {
        "objid": 3002, "sensor": "CPU Load", "device": "srv-sql-01", "group": "Servers",
        "probe": "Local Probe", "status": "Warning", "status_raw": 4,
        "message_raw": "CPU load 91 %", "lastvalue": "91 %", "priority_raw": 4, "parentid": 3010,
    },
    {
        "objid": 3100, "sensor": "Memory", "device": "srv-app-02", "group": "Servers",
        "probe": "Local Probe", "status": "Unusual", "status_raw": 10,
        "message_raw": "Unusual value compared to previous weeks", "lastvalue": "78 %", "priority_raw": 2,
        "parentid": 3099,
    },
    {
        "objid": 4001, "sensor": "HTTP", "device": "intranet", "group": "Web", "probe": "Local Probe",
        "status": "Down (Acknowledged)", "status_raw": 13,
        "message_raw": "Acknowledged by admin: working on it", "priority_raw": 3, "downtimesince": "1 d 2 h",
        "parentid": 4000,
    },
    up(2059, "Uptime", "core-sw-01", "Network", 2057, "41 d"),
    up(2060, "Port 1 Traffic", "core-sw-01", "Network", 2057, "12.4 Mbit/s"),
    up(2061, "CPU Load", "core-sw-01", "Network", 2057, "7 %"),
    up(2062, "Memory", "core-sw-01", "Network", 2057, "38 %"),
    up(2201, "Ping", "core-sw-02", "Network", 2199, "1 ms"),
    up(3003, "Ping", "srv-file-01", "Servers", 3000, "0 ms"),
    up(3011, "Ping", "srv-sql-01", "Servers", 3010, "0 ms"),
    up(3101, "Ping", "srv-app-02", "Servers", 3099, "1 ms"),
    up(2102, "HTTP", "www.example.com", "Web", 2100, "212 ms"),
    up(4002, "Ping", "intranet", "Web", 4000, "2 ms"),
    {
        "objid": 1003, "sensor": "Ping", "device": "fw-milano", "group": "Branch Milano",
        "probe": "Remote Probe Milano", "status": "Paused by User", "status_raw": 7,
        "message_raw": "Paused by user: maintenance", "priority_raw": 3, "parentid": 1002,
    },
]

PROBES = [
    {"objid": 1, "name": "Local Probe", "status": "Up", "status_raw": 3, "parentid": 0},
    {"objid": 1000, "name": "Remote Probe Milano", "status": "Up", "status_raw": 3, "parentid": 0},
]

GROUPS = [
    {"objid": 0, "name": "Root", "status": "Up", "status_raw": 3, "parentid": -1},
    {"objid": 1, "name": "Local Probe", "status": "Up", "status_raw": 3, "parentid": 0},
    {"objid": 1000, "name": "Remote Probe Milano", "status": "Up", "status_raw": 3, "parentid": 0},
    {"objid": 50, "name": "Network", "probe": "Local Probe", "status": "Up", "status_raw": 3, "parentid": 1},
    {"objid": 51, "name": "Servers", "probe": "Local Probe", "status": "Up", "status_raw": 3, "parentid": 1},
    {"objid": 52, "name": "Web", "probe": "Local Probe", "status": "Up", "status_raw": 3, "parentid": 1},
    {"objid": 1001, "name": "Branch Milano", "probe": "Remote Probe Milano", "status": "Up", "status_raw": 3, "parentid": 1000},
]


def device(objid, name, host, group, parent, status="Up", status_raw=3, probe="Local Probe"):
    return {
        "objid": objid, "name": name, "host": host, "group": group, "probe": probe,
        "status": status, "status_raw": status_raw, "message_raw": "OK", "priority_raw": 3, "parentid": parent,
    }


DEVICES = [
    device(2057, "core-sw-01", "10.0.0.2", "Network", 50),
    device(2199, "core-sw-02", "10.0.0.3", "Network", 50),
    device(3000, "srv-file-01", "srv-file-01.lan", "Servers", 51),
    device(3010, "srv-sql-01", "srv-sql-01.lan", "Servers", 51),
    device(3099, "srv-app-02", "srv-app-02.lan", "Servers", 51),
    device(2100, "www.example.com", "www.example.com", "Web", 52),
    device(4000, "intranet", "intranet.lan", "Web", 52),
    device(1002, "fw-milano", "10.20.0.1", "Branch Milano", 1001, "Paused by User", 7, "Remote Probe Milano"),
]

MESSAGES = [
    {"objid": 2058, "datetime": "01/12/2026 13:46:05", "datetime_raw": 46357.5737, "parent": "core-sw-01",
     "type": "Ping", "name": "Ping", "status": "Down", "message_raw": "Timeout (code: PE018)"},
    {"objid": 2200, "datetime": "01/12/2026 13:23:12", "datetime_raw": 46357.5578, "parent": "core-sw-02",
     "type": "SNMP Traffic", "name": "SNMP Traffic Port 24", "status": "Down (Partial)",
     "message_raw": "1 of 2 cluster nodes report Down"},
    {"objid": 3002, "datetime": "01/12/2026 13:10:44", "datetime_raw": 46357.5491, "parent": "srv-sql-01",
     "type": "WMI CPU Load", "name": "CPU Load", "status": "Warning", "message_raw": "CPU load 91 %"},
    {"objid": 4001, "datetime": "01/12/2026 12:58:01", "datetime_raw": 46357.5403, "parent": "intranet",
     "type": "HTTP", "name": "HTTP", "status": "Down (Acknowledged)", "message_raw": "Acknowledged by admin: working on it"},
    {"objid": 1002, "datetime": "01/12/2026 12:30:00", "datetime_raw": 46357.5208, "parent": "Branch Milano",
     "type": "Device", "name": "fw-milano", "status": "Paused", "message_raw": "Paused by user: maintenance"},
    {"objid": 2101, "datetime": "01/12/2026 11:42:19", "datetime_raw": 46357.4877, "parent": "www.example.com",
     "type": "SSL Certificate", "name": "SSL Certificate", "status": "Down", "message_raw": "Certificate expires in 3 days"},
    {"objid": 3003, "datetime": "01/12/2026 10:05:33", "datetime_raw": 46357.4205, "parent": "srv-file-01",
     "type": "Ping", "name": "Ping", "status": "Up", "message_raw": "OK"},
    {"objid": 0, "datetime": "01/12/2026 08:00:00", "datetime_raw": 46357.3333, "parent": "",
     "type": "System", "name": "PRTG Core Server", "status": "System Start", "message_raw": "PRTG Core Server started"},
]

PARENTS = {}
for _row in GROUPS + DEVICES + SENSORS:
    PARENTS[_row["objid"]] = _row.get("parentid")


def ancestors(objid):
    result = []
    parent = PARENTS.get(objid)
    while parent is not None and parent not in result and parent >= 0:
        result.append(parent)
        parent = PARENTS.get(parent)
    return result


COUNT_COLUMNS = {
    5: "downsens", 14: "partialdownsens", 13: "downacksens", 4: "warnsens", 10: "unusualsens", 3: "upsens",
    7: "pausedsens", 8: "pausedsens", 9: "pausedsens", 11: "pausedsens", 12: "pausedsens",
}


def object_row(row):
    """A probe, group or device row with the sensor count columns PRTG adds."""
    counts = {name: 0 for name in set(COUNT_COLUMNS.values()) | {"undefinedsens"}}
    total = 0
    for sensor in SENSORS:
        if row["objid"] == sensor["parentid"] or row["objid"] in ancestors(sensor["objid"]):
            counts[COUNT_COLUMNS.get(sensor["status_raw"], "undefinedsens")] += 1
            total += 1
    result = dict(row, totalsens=total, **{name + "_raw": value for name, value in counts.items()}, **counts)
    if row in GROUPS:
        result["groupnum"] = sum(1 for group in GROUPS if group.get("parentid") == row["objid"] and group["objid"] != row["objid"])
        result["devicenum"] = sum(1 for device in DEVICES if device["parentid"] == row["objid"])
    return result


def matches(value, wanted):
    """filter_xyz=value, or filter_xyz=@sub(text) for a case-insensitive substring."""
    if value is None:
        return False
    if wanted.startswith("@sub(") and wanted.endswith(")"):
        return wanted[5:-1].lower() in str(value).lower()
    return str(value) == wanted


STATUS = {
    "Version": "25.1.104.1946+", "Alarms": "2", "PartialAlarms": "1", "AckAlarms": "1",
    "WarnSens": "2", "UnusualSens": "1", "UpSens": "312", "PausedSens": "4",
    "ReadOnlyUser": "false", "ReadOnlyAllowAcknowledge": "false", "IsAdminUser": "true",
}

ACTIONS = {
    "/api/acknowledgealarm.htm", "/api/pause.htm", "/api/pauseobjectfor.htm", "/api/scannow.htm",
    "/api/discovernow.htm",
}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        query = parse_qs(url.query)
        with open(LOG, "a", encoding="utf-8") as log:
            log.write(self.path + "\n")

        if query.get("apitoken", [""])[0] != TOKEN:
            return self.reply(401, '<?xml version="1.0"?><prtg><error>Unauthorized</error></prtg>', "text/xml")
        if url.path == "/api/table.json":
            return self.table(query)
        if url.path == "/api/getstatus.htm":
            return self.reply(200, json.dumps(STATUS))
        if url.path in ACTIONS:
            return self.reply(200, "<HTML><BODY>OK</BODY></HTML>", "text/html")
        if url.path == "/api/duplicateobject.htm":
            self.send_response(302)
            self.send_header("Location", "/device.htm?id=9001")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return None
        return self.reply(404, "not found", "text/plain")

    def table(self, query):
        content = query.get("content", ["sensors"])[0]
        if content == "sensors":
            rows = [dict(row, name=row["sensor"]) for row in SENSORS]
        elif content == "probes":
            # Like PRTG, the probes table also lists groups; filter_parentid=0 keeps the probes.
            rows = [object_row(row) for row in GROUPS]
        elif content == "groups":
            rows = [object_row(row) for row in GROUPS]
        elif content == "devices":
            rows = [object_row(row) for row in DEVICES]
        elif content == "messages":
            rows = MESSAGES
        else:
            return self.reply(400, '<?xml version="1.0"?><prtg><error>Unknown content</error></prtg>', "text/xml")

        # id=X: X and everything below it.
        scope = query.get("id", [None])[0]
        if scope is not None and content != "messages":
            rows = [row for row in rows if row["objid"] == int(scope) or int(scope) in ancestors(row["objid"])]
        for key, values in query.items():
            if not key.startswith("filter_") or key == "filter_drel":
                continue
            column = key[len("filter_"):]
            if column == "status":
                wanted = {int(value) for value in values}
                rows = [row for row in rows if row.get("status_raw") in wanted]
            else:
                rows = [row for row in rows if any(matches(row.get(column), value) for value in values)]
        total = len(rows)
        count = int(query.get("count", ["500"])[0])
        rows = rows[:count]
        body = {"prtg-version": STATUS["Version"], "treesize": total, content: rows}
        return self.reply(200, json.dumps(body))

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
