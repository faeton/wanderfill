#!/usr/bin/env python3
"""Reads a trip log pulled from the phone (ride-log.jsonl, the schema at the top of
apple/App/Wanderfill/RideLog.swift) and prints what it shows: the trips, every stop with an
alert or a tap, the reason a stop marked Done had no alert, and the GPS. The same rules as
RideLogSummary.swift. Standard library only. It reads the files it is given and writes
nothing; nothing leaves this Mac.

  ride-log.py ride-log.1.jsonl ride-log.jsonl            the summary of every day
  ride-log.py --day 2026-12-10 ride-log.jsonl            one local date
  ride-log.py --waypoints ride-log.jsonl | xcrun simctl location <udid> start -
                                                          the written fixes as lat,lon lines,
                                                          to replay a day through a simulator

A trip log is a diagnostic of the trial: an alert, a distance or a Done is never a visit.
"""
import argparse
import json
import sys
from datetime import datetime


def parse_time(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


def read(paths, day=None):
    lines, unreadable = [], 0
    for path in paths:
        with open(path, "rb") as handle:
            data = handle.read()
        # Each line is decoded by itself: a character torn by a crash spoils only its line.
        for chunk in data.split(b"\n"):
            if not chunk.strip():
                continue
            try:
                raw = chunk.decode("utf-8")
                obj = json.loads(raw)
                obj["_t"] = parse_time(obj["t"])
                obj["e"]
            except (ValueError, KeyError, TypeError):
                unreadable += 1
                continue
            if day and not obj["t"].startswith(day):
                continue
            lines.append(obj)
    return lines, unreadable


def metres(value):
    return f"{value / 1000:.1f} km" if value >= 1000 else f"{round(value)} m"


def duration(seconds):
    total = round(seconds)
    if total < 60:
        return f"{total} s"
    if total < 3600:
        return f"{total // 60} min" if total % 60 == 0 else f"{total // 60} min {total % 60} s"
    return f"{total // 3600} h {total % 3600 // 60} min"


def summarize(lines, radius=100.0):
    s = {"sessions": [], "stops": {}, "gap": None, "rejected": 0, "errors": 0, "alerts": 0}
    state = {"open": None, "day": None, "radius": None, "fix": False, "failed": set(),
             "bg": False, "bg_since": None, "bg_total": 0.0, "total": 0.0, "last": None,
             "runs": {}, "answered": {}}

    def stop(sid, fields):
        entry = s["stops"].setdefault(sid, {
            "id": sid, "n": None, "name": "", "day": None, "alerts": [], "marks": [],
            "closest": None, "repeats": {}})
        if isinstance(fields.get("n"), int):
            entry["n"] = fields["n"]
        if fields.get("name"):
            entry["name"] = fields["name"]
        if fields.get("day"):
            entry["day"] = fields["day"]
        return entry

    def gap(value):
        if isinstance(value, (int, float)):
            s["gap"] = max(s["gap"] or 0, value)

    def close(end, stopped, reason):
        index = state["open"]
        if index is None:
            return
        session = s["sessions"][index]
        session["end"] = end
        if stopped:
            session["stop"] = end
            session["reason"] = reason
        span = (end - session["start"]).total_seconds()
        if not state["fix"]:
            gap(span)
        if state["bg"] and state["bg_since"]:
            state["bg_total"] += max(0, (end - state["bg_since"]).total_seconds())
        state["total"] += span
        state.update(open=None, day=None, radius=None, fix=False, failed=set(), bg=False,
                     bg_since=None)

    for o in lines:
        e, t = o["e"], o["_t"]
        # A rotation in the middle of a trip continues it.
        opened = e == "sessionStarted" or (e == "logOpened" and o.get("rotated") is not True)
        if opened and state["last"]:
            close(state["last"], False, None)
        if e == "sessionContinued" and state["open"] is None:
            started = parse_time(o["started"]) if isinstance(o.get("started"), str) else t
            state["day"], state["radius"] = o.get("day"), o.get("radius")
            state["fix"] = bool(o.get("hadFix"))
            s["sessions"].append({"day": state["day"], "start": started, "end": t, "stop": None,
                                  "reason": None, "b0": o.get("batteryStart"), "b1": None,
                                  "notifications": None})
            state["open"] = len(s["sessions"]) - 1
            state["bg"] = o.get("app") == "background"
            state["bg_since"] = t if state["bg"] else None
        if e == "sessionStarted":
            state["day"], state["radius"] = o.get("day"), o.get("radius")
            s["sessions"].append({"day": state["day"], "start": t, "end": t, "stop": None,
                                  "reason": None, "b0": None, "b1": None,
                                  "notifications": o.get("notifications")})
            state["open"] = len(s["sessions"]) - 1
            state["bg"] = o.get("app") == "background"
            state["bg_since"] = t if state["bg"] else None
        elif e == "plan":
            for item in o.get("stops", []):
                if "id" in item:
                    stop(item["id"], item)
        elif e == "battery" and state["open"] is not None and isinstance(o.get("level"), int):
            key = "b0" if o.get("why") == "start" else "b1"
            s["sessions"][state["open"]][key] = o["level"]
        elif e == "fix":
            if state["open"] is not None:
                state["fix"] = True
            gap(o.get("gap"))
            gap(o.get("since"))
        elif e == "rejectEnd":
            s["rejected"] += o.get("n", 0)
        elif e == "gpsFailed":
            s["errors"] += 1
        elif e in ("alert", "followUp"):
            kind = "approach" if e == "alert" else o.get("kind", "follow-up")
            s["alerts"] += 1
            dists, names = o.get("dist", []), o.get("names", [])
            for i, sid in enumerate(o.get("stops", [])):
                entry = stop(sid, {})
                if not entry["name"] and i < len(names):
                    entry["name"] = names[i]
                dist = dists[i] if i < len(dists) else None
                entry["alerts"].append({"t": t, "dist": dist, "kind": kind})
                runs = state["runs"].setdefault(sid, {})
                runs[kind] = runs.get(kind, 0) + 1
                if runs[kind] > 1:
                    entry["repeats"][kind] = max(entry["repeats"].get(kind, 0), runs[kind])
        elif e == "alertAnswered" and "stop" in o and "to" in o:
            state["answered"][o["stop"]] = o["to"]
        elif e == "alertFailed":
            state["failed"].update(o.get("stops", []))
        elif e == "progress" and "stop" in o:
            entry = stop(o["stop"], o)
            running = bool(o.get("running")) and state["open"] is not None
            to = o.get("to", "")
            if to == "pending":
                state["runs"].pop(o["stop"], None)
            from_alert = state["answered"].pop(o["stop"], None) == to
            entry["marks"].append({"t": t, "to": o.get("to", ""), "dist": o.get("dist"),
                                   "running": running, "day": o.get("day", entry["day"]),
                                   "session_day": state["day"] if running else None,
                                   "radius": state["radius"], "had_fix": running and state["fix"],
                                   "failed": running and o["stop"] in state["failed"],
                                   "approach": None, "from_alert": from_alert})
        elif e == "approach" and "stop" in o:
            entry = stop(o["stop"], o)
            closest = o.get("closest")
            if closest is not None and (entry["closest"] is None or closest < entry["closest"]):
                entry["closest"] = closest
            marks = entry["marks"]
            if (o.get("why") == "progress" and marks and marks[-1]["approach"] is None
                    and marks[-1]["running"]):
                marks[-1]["approach"] = o
        elif e == "dayAssigned" and "stop" in o:
            stop(o["stop"], o)
        elif e == "app" and state["open"] is not None:
            if o.get("state") == "background" and not state["bg"]:
                state["bg"], state["bg_since"] = True, t
            elif o.get("state") == "foreground" and state["bg"]:
                state["bg_total"] += max(0, (t - state["bg_since"]).total_seconds())
                state["bg"], state["bg_since"] = False, None
        elif e == "sessionStopped":
            gap(o.get("lastFix"))
            close(t, True, o.get("reason"))
        state["last"] = t
        if state["open"] is not None:
            s["sessions"][state["open"]]["end"] = t
    if state["last"]:
        close(state["last"], False, None)
    s["background"] = min(1, state["bg_total"] / state["total"]) if state["total"] > 0 else None
    for entry in s["stops"].values():
        entry["reason"] = None
        mark = entry["marks"][-1] if entry["marks"] else None
        if mark and mark["to"] == "done" and not entry["alerts"]:
            entry["reason"] = reason(mark, radius)
    return s


def reason(mark, fallback):
    radius = mark["radius"] or fallback
    if not mark["running"]:
        return "No trip was running when it was marked Done."
    if mark["day"] and mark["session_day"] and mark["day"] != mark["session_day"]:
        return f"It was planned for {mark['day']}; the trip running was for {mark['session_day']}."
    approach = mark["approach"]
    closest = approach.get("closest") if approach else None
    if not mark["had_fix"] or closest is None:
        if mark["had_fix"]:
            return "The log does not say."
        return "It was marked Done before the trip had an accepted fix."
    near = approach.get("rejNear", 0)
    if closest > radius and near > 0:
        low, high = approach.get("rejAccMin"), approach.get("rejAccMax")
        span = ""
        if low is not None and high is not None:
            span = (f" (reported ±{round(low)} m)" if low == high
                    else f" (reported ±{round(low)}–{round(high)} m)")
        return (f"{near} fixes within {metres(radius)} of it were rejected for accuracy{span}; "
                f"the closest accepted fix was {metres(closest)}.")
    if closest > radius:
        return (f"The closest accepted fix was {metres(closest)} from it; the alert radius was "
                f"{metres(radius)}.")
    if mark["failed"]:
        return "An alert for it was not delivered: iOS refused it or notifications were off."
    return "The log does not say."


def hm(t):
    return t.strftime("%H:%M")


def report(s, unreadable, out):
    if not s["sessions"]:
        print("No trip in the log.", file=out)
    for session in s["sessions"]:
        day = session["start"].strftime("%Y-%m-%d")
        span = f"{day} {hm(session['start'])}–{hm(session['end'])}"
        if session["stop"] is None:
            span += " (no Stop logged)"
        parts = [span, duration((session["end"] - session["start"]).total_seconds())]
        if session["b0"] is not None:
            end = f" → {session['b1']}%" if session["b1"] is not None else ""
            parts.append(f"battery {session['b0']}%" + end)
        if session["notifications"] is False:
            parts.append("notifications off")
        print("Trip " + " · ".join(parts), file=out)
    gap = s["gap"]
    gps = [f"Longest without an accepted fix {duration(gap)}" if gap and gap >= 30
           else "No GPS gap over 30 s", f"{s['rejected']} rejected fixes"]
    if s["background"] is not None:
        gps.append(f"{round(s['background'] * 100)}% in background")
    if s["errors"]:
        gps.append(f"{s['errors']} GPS errors")
    print("GPS: " + " · ".join(gps), file=out)
    stops = sorted(s["stops"].values(),
                   key=lambda x: (x["n"] if x["n"] is not None else 1 << 30, x["id"]))
    repeated = [x for x in stops if x["repeats"]]
    line = f"{s['alerts']} {'alert' if s['alerts'] == 1 else 'alerts'}"
    if repeated:
        line += "; repeated: " + ", ".join(
            f"stop {x['n'] if x['n'] is not None else x['name']} {k} ×{x['repeats'][k]}"
            for x in repeated for k in sorted(x["repeats"]))
    elif s["alerts"]:
        line += ", none repeated"
    print(line, file=out)
    for x in stops:
        if not x["alerts"] and not x["marks"]:
            continue
        facts = [f"{a['kind'][:1].upper() + a['kind'][1:]} {hm(a['t'])}"
                 + (f" at {metres(a['dist'])}" if a["dist"] is not None else "")
                 for a in x["alerts"]]
        if x["marks"]:
            m = x["marks"][-1]
            label = {"done": "Done", "later": "Later", "pending": "To go"}.get(m["to"], m["to"])
            at = f" at {metres(m['dist'])}" if m["dist"] is not None else ""
            facts.append(f"{label} {hm(m['t'])}" + at
                         + (", from the alert" if m["from_alert"] else ""))
        if x["closest"] is not None:
            facts.append(f"closest accepted fix {metres(x['closest'])}")
        n = x["n"] if x["n"] is not None else "-"
        print(f"  {n} {x['name']}: " + " · ".join(facts), file=out)
        if x["reason"]:
            print(f"      No alert: {x['reason']}", file=out)
    if unreadable:
        print(f"{unreadable} unreadable lines skipped", file=out)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Summarize a Wanderfill trip log (read-only).")
    parser.add_argument("files", nargs="+",
                        help="ride-log.1.jsonl and ride-log.jsonl, oldest first")
    parser.add_argument("--day", help="only lines written on this local date, YYYY-MM-DD")
    parser.add_argument("--radius", type=float, default=100,
                        help="alert radius when the log lacks it")
    parser.add_argument("--waypoints", action="store_true",
                        help="print the written fixes as lat,lon lines for "
                             "`xcrun simctl location <udid> start -`")
    args = parser.parse_args(argv)
    lines, unreadable = read(args.files, args.day)
    if args.waypoints:
        for o in lines:
            if o["e"] == "fix" and "lat" in o and "lon" in o:
                print(f"{o['lat']:.6f},{o['lon']:.6f}")
        return 0
    report(summarize(lines, args.radius), unreadable, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
