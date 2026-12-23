#!/usr/bin/env python3
"""Generate a consolidated self-contained HTML test dashboard and Markdown job summary
from .xcresult bundles in macos/build/reports/."""

import datetime
import glob
import html
import json
import os
import re
import subprocess
import sys

REPORTS_DIR = os.environ.get("CATNOTCH_REPORTS_DIR", "macos/build/reports")
OUT_HTML = os.path.join(REPORTS_DIR, "test-dashboard.html")
OUT_MD = os.path.join(REPORTS_DIR, "summary.md")
HISTORY_JSON = os.path.join(REPORTS_DIR, "history.json")


def run_cmd(cmd):
    env = os.environ.copy()
    if "DEVELOPER_DIR" not in env and os.path.isdir("/Applications/Xcode.app/Contents/Developer"):
        env["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
    try:
        return subprocess.check_output(cmd, stderr=subprocess.DEVNULL, text=True, env=env)
    except Exception:
        return ""


def parse_xcresult(path):
    name = os.path.basename(path).replace(".xcresult", "")
    summary_raw = run_cmd(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", path])
    summary = {}
    if summary_raw:
        try:
            summary = json.loads(summary_raw)
        except Exception:
            summary = {}

    passed = int(summary.get("passedTests", 0))
    failed = int(summary.get("failedTests", 0))
    skipped = int(summary.get("skippedTests", 0))
    expected_failures = int(summary.get("expectedFailures", 0))
    total = int(summary.get("totalTestCount", 0)) or (passed + failed + skipped + expected_failures)
    start = summary.get("startTime")
    finish = summary.get("finishTime")
    duration = (finish - start) if (isinstance(start, (int, float)) and isinstance(finish, (int, float))) else 0.0
    result = summary.get("result", "Passed" if failed == 0 and total > 0 else "Unknown")

    cov_raw = run_cmd(["xcrun", "xccov", "view", "--report", path])
    targets = []
    for line in cov_raw.splitlines():
        m = re.match(r"^(CatNotch\S*)\s+([\d.]+)%\s+\((\d+)/(\d+)\)", line)
        if m:
            targets.append({
                "target": m.group(1),
                "pct": float(m.group(2)),
                "covered": int(m.group(3)),
                "total": int(m.group(4)),
            })

    return {
        "name": name,
        "result": result,
        "total": total,
        "passed": passed,
        "failed": failed,
        "skipped": skipped,
        "duration": round(duration, 2),
        "coverage": targets,
    }


def main():
    os.makedirs(REPORTS_DIR, exist_ok=True)
    bundles = sorted(glob.glob(os.path.join(REPORTS_DIR, "*.xcresult")))
    suites = [parse_xcresult(b) for b in bundles]

    tot_tests = sum(s["total"] for s in suites)
    tot_passed = sum(s["passed"] for s in suites)
    tot_failed = sum(s["failed"] for s in suites)
    tot_skipped = sum(s["skipped"] for s in suites)
    tot_duration = round(sum(s["duration"] for s in suites), 2)

    # Load and update historical trends
    history = []
    if os.path.exists(HISTORY_JSON):
        try:
            with open(HISTORY_JSON, "r") as f:
                history = json.load(f)
        except Exception:
            history = []

    now_iso = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    if suites:
        history.append({
            "timestamp": now_iso,
            "total": tot_tests,
            "passed": tot_passed,
            "failed": tot_failed,
            "skipped": tot_skipped,
            "duration": tot_duration,
        })
        history = history[-30:]
        with open(HISTORY_JSON, "w") as f:
            json.dump(history, f, indent=2)

    # Collect visual diff artifacts if present
    snap_dir = os.environ.get("CATNOTCH_SNAPSHOT_ARTIFACTS_DIR", os.path.join(REPORTS_DIR, "snapshot-artifacts"))
    diffs = []
    if os.path.isdir(snap_dir):
        for diff_png in sorted(glob.glob(os.path.join(snap_dir, "*", "diff.png"))):
            diffs.append(os.path.basename(os.path.dirname(diff_png)))

    rows_html = "".join(
        f"<tr><td><code>{html.escape(s['name'])}</code></td>"
        f"<td><strong>{html.escape(s['result'])}</strong></td>"
        f"<td>{s['total']}</td><td style='color:#a6e3a1'>{s['passed']}</td>"
        f"<td style='color:#f38ba8'>{s['failed']}</td><td style='color:#f9e2af'>{s['skipped']}</td>"
        f"<td>{s['duration']}s</td></tr>"
        for s in suites
    ) or "<tr><td colspan='7'>No .xcresult bundles found in reports directory.</td></tr>"

    cov_rows = []
    seen_targets = {}
    for s in suites:
        for c in s["coverage"]:
            prev = seen_targets.get(c["target"])
            if prev is None or c["pct"] > prev["pct"]:
                seen_targets[c["target"]] = c
    for t, c in seen_targets.items():
        cov_rows.append(f"<tr><td><code>{html.escape(t)}</code></td><td>{c['pct']:.2f}%</td><td>{c['covered']} / {c['total']}</td></tr>")
    cov_html = "".join(cov_rows) or "<tr><td colspan='3'>No coverage data available.</td></tr>"

    hist_html = "".join(
        f"<tr><td><code>{html.escape(h['timestamp'])}</code></td><td>{h['total']}</td><td>{h['passed']}</td><td>{h['failed']}</td><td>{h['duration']}s</td></tr>"
        for h in reversed(history[-10:])
    ) or "<tr><td colspan='5'>No historical runs recorded yet.</td></tr>"

    html_doc = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>CatNotch Test Dashboard</title>
<style>
  body {{ font-family: -apple-system, BlinkMacSystemFont, sans-serif; background:#0f1117; color:#e6e9f2; padding:28px; max-width:1200px; margin:auto; }}
  h1, h2 {{ margin: 0 0 12px; }}
  h2 {{ margin-top: 28px; border-bottom: 1px solid #2c3142; padding-bottom: 6px; }}
  .kpis {{ display:grid; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); gap:12px; margin:16px 0; }}
  .card {{ background:#181b24; border:1px solid #2c3142; border-radius:10px; padding:14px; }}
  .val {{ font-size:26px; font-weight:700; margin-top:4px; }}
  table {{ width:100%; border-collapse:collapse; background:#181b24; border:1px solid #2c3142; border-radius:10px; overflow:hidden; }}
  th, td {{ padding:10px 12px; text-align:left; border-bottom:1px solid #2c3142; font-size:13px; }}
  th {{ background:#202431; color:#9aa3b8; text-transform:uppercase; font-size:11px; }}
  code {{ background:#202431; padding:2px 6px; border-radius:4px; color:#94e2d5; }}
</style>
</head>
<body>
<h1>CatNotch Test Report</h1>
<p>Generated at <code>{now_iso}</code> from <code>{html.escape(REPORTS_DIR)}</code></p>
<div class="kpis">
  <div class="card"><div>Total Tests</div><div class="val">{tot_tests}</div></div>
  <div class="card"><div>Passed</div><div class="val" style="color:#a6e3a1">{tot_passed}</div></div>
  <div class="card"><div>Failed</div><div class="val" style="color:#f38ba8">{tot_failed}</div></div>
  <div class="card"><div>Skipped</div><div class="val" style="color:#f9e2af">{tot_skipped}</div></div>
  <div class="card"><div>Total Duration</div><div class="val">{tot_duration}s</div></div>
</div>
<h2>Suite Results</h2>
<table><thead><tr><th>Suite</th><th>Status</th><th>Total</th><th>Passed</th><th>Failed</th><th>Skipped</th><th>Duration</th></tr></thead><tbody>{rows_html}</tbody></table>
<h2>Measured Code Coverage</h2>
<table><thead><tr><th>Target</th><th>Coverage</th><th>Lines</th></tr></thead><tbody>{cov_html}</tbody></table>
<h2>Visual Diffs</h2>
<p>{("Failing visual diffs: " + ", ".join(diffs)) if diffs else "No visual regression diffs detected."}</p>
<h2>Historical Trends (Last 10 Runs)</h2>
<table><thead><tr><th>Timestamp</th><th>Total</th><th>Passed</th><th>Failed</th><th>Duration</th></tr></thead><tbody>{hist_html}</tbody></table>
<h2>Remaining Physical-Hardware Verification</h2>
<ul>
  <li>Built-in MacBook hardware notch cutout alignment across Spaces and fullscreen apps</li>
  <li>Physical external monitor hot-plug / unplug / lid-close transitions</li>
  <li>Live MediaRemote playback with Apple Music / Spotify and AirPods Bluetooth arrival</li>
  <li>TCC permission prompts (Calendar, Reminders, Screenshots) on signed/updated builds</li>
</ul>
</body>
</html>"""

    with open(OUT_HTML, "w") as f:
        f.write(html_doc)

    md_lines = [
        "### CatNotch Test Summary",
        "",
        f"- **Total:** {tot_tests} | **Passed:** {tot_passed} | **Failed:** {tot_failed} | **Skipped:** {tot_skipped} | **Duration:** {tot_duration}s",
        "",
        "| Suite | Result | Total | Passed | Failed | Skipped | Duration |",
        "| --- | --- | ---: | ---: | ---: | ---: | ---: |",
    ]
    for s in suites:
        md_lines.append(f"| `{s['name']}` | {s['result']} | {s['total']} | {s['passed']} | {s['failed']} | {s['skipped']} | {s['duration']}s |")
    if seen_targets:
        md_lines.extend(["", "**Measured Coverage:** " + ", ".join(f"`{t}` {c['pct']:.2f}%" for t, c in seen_targets.items())])
    with open(OUT_MD, "w") as f:
        f.write("\n".join(md_lines) + "\n")

    print(f"Generated {OUT_HTML} and {OUT_MD}")


if __name__ == "__main__":
    main()
