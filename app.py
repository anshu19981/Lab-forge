#!/usr/bin/env python3
"""
Pentest Lab Control Panel — backend
Wraps setup_all_labs.sh with a web GUI: start/stop individual labs,
start/stop all, live status polling, live job logs, and lab info cards.

WHY THIS VERSION IS DIFFERENT
------------------------------
The old backend called setup_all_labs.sh with subprocess.run() and made
the HTTP request *wait* for it to finish before responding. For labs like
crAPI / WebGoat / NodeGoat that pull or build multi-GB images, that single
request could take several minutes — and because Flask's built-in dev
server isn't threaded unless you say so, the ENTIRE app froze for that
whole window: other lab toggles queued up behind it, and even the 5s
status poll stalled. That's exactly what "kuch labs jaldi start nahi
hoti" looks like from the outside — it's not that docker is slow, it's
that the whole server is blocked on one request.

Fix: every start/stop spawns a background thread immediately and the
HTTP handler returns right away (`threaded=True` also means concurrent
requests no longer queue behind each other at all). The frontend polls
/api/job/<key> for live streamed output and /api/status (docker ps) for
ground-truth running state, so multiple labs can genuinely be
pulling/building at the same time without the UI ever locking up.
"""
import json
import subprocess
import os
import threading
import time
import traceback
from pathlib import Path
from flask import Flask, jsonify, render_template, request

BASE_DIR = Path(__file__).resolve().parent
app = Flask(
    __name__,
    template_folder=str(BASE_DIR / "templates"),
    static_folder=str(BASE_DIR / "static"),
)

# Path to the lab management script — override with LAB_SCRIPT_PATH env var if needed
SCRIPT_PATH = os.environ.get(
    "LAB_SCRIPT_PATH",
    str(BASE_DIR / "setup_all_labs.sh")
)

# ---------------------------------------------------------------------------
# Lab metadata — shown as info cards in the GUI. Container name is used to
# check live status via `docker ps`. `first_start_eta` is a rough,
# first-run-only estimate (cached pulls/builds are much faster on repeat
# starts) so the UI can set expectations instead of just looking stuck.
# ---------------------------------------------------------------------------
LABS = {
    "crapi": {
        "name": "crAPI",
        "full_name": "Completely Ridiculous API",
        "category": "API",
        "stack": "Node.js / Python / Go microservices",
        "url": "http://localhost:8888",
        "container": "crapi",
        "difficulty": "Intermediate",
        "first_start_eta": "~3-5 min (first pull)",
        "description": "A deliberately vulnerable modern microservices application built to mirror a real-world API architecture. Covers the OWASP API Top 10 in a realistic multi-service setup.",
        "focus": ["Broken Object Level Authorization (BOLA)", "Mass assignment", "SSRF via file upload/conversion", "JWT algorithm confusion"]
    },
    "vampi": {
        "name": "VAmPI",
        "full_name": "Vulnerable API",
        "category": "API",
        "stack": "Python / Flask",
        "url": "http://localhost:5000",
        "container": "vampi_lab",
        "difficulty": "Beginner",
        "first_start_eta": "~1 min (local build)",
        "description": "A lightweight Flask API where every OWASP API Top 10 (2023) category maps to a dedicated endpoint. Has a toggle for a patched vs vulnerable version for comparison.",
        "focus": ["Broken authentication", "Excessive data exposure", "Mass assignment", "Rate limiting gaps"]
    },
    "dvga": {
        "name": "DVGA",
        "full_name": "Damn Vulnerable GraphQL Application",
        "category": "API",
        "stack": "Python / Flask / GraphQL",
        "url": "http://localhost:5013",
        "container": "dvga_lab",
        "difficulty": "Intermediate",
        "first_start_eta": "~1-2 min (local build)",
        "description": "The reference lab for GraphQL-specific attack classes that REST-focused labs don't cover.",
        "focus": ["Introspection-based schema extraction", "Batching/brute-force attacks", "Injection via GraphQL variables", "Denial of service via nested queries"]
    },
    "juiceshop": {
        "name": "Juice Shop",
        "full_name": "OWASP Juice Shop",
        "category": "Web",
        "stack": "Node.js / Angular",
        "url": "http://localhost:3000",
        "container": "juiceshop_lab",
        "difficulty": "Beginner to Advanced",
        "first_start_eta": "~1 min (image pull)",
        "description": "The most popular OWASP training app. A full e-commerce site with 100+ challenges and a built-in scoreboard, covering both frontend and REST API vulnerabilities.",
        "focus": ["Broken access control", "Injection", "Client-side security", "REST API abuse"]
    },
    "wrongsecrets": {
        "name": "WrongSecrets",
        "full_name": "OWASP WrongSecrets",
        "category": "Web",
        "stack": "Java / Spring",
        "url": "http://localhost:8085",
        "container": "wrongsecrets_lab",
        "difficulty": "Intermediate",
        "first_start_eta": "~1 min (image pull)",
        "description": "Focused entirely on secrets management failures — the kind of findings that show up constantly in real bug bounty and pentest engagements.",
        "focus": ["Hardcoded secrets in source/env", "Docker layer secret leakage", "CI/CD leaked credentials"]
    },
    "dvwa": {
        "name": "DVWA",
        "full_name": "Damn Vulnerable Web Application",
        "category": "Web",
        "stack": "PHP / MySQL",
        "url": "http://localhost:8081",
        "container": "dvwa_lab",
        "difficulty": "Beginner",
        "first_start_eta": "~1 min (image pull)",
        "description": "The classic starting point for web pentesting. A security-level dial (low/medium/high) lets you practice the same vulnerability class against increasingly hardened filters.",
        "focus": ["SQL injection", "XSS", "Command injection", "File upload/inclusion"]
    },
    "webgoat": {
        "name": "WebGoat",
        "full_name": "OWASP WebGoat + WebWolf",
        "category": "Web",
        "stack": "Java / Spring Boot",
        "url": "http://localhost:8082/WebGoat",
        "container": "webgoat_lab",
        "difficulty": "Beginner to Intermediate",
        "first_start_eta": "~2 min (image pull)",
        "description": "OWASP's flagship lesson-based training app, actively maintained with modern vulnerability classes. WebWolf is its companion 'attacker' box for phishing and file-drop exercises.",
        "focus": ["JWT vulnerabilities", "SSRF", "Insecure deserialization", "XXE", "Access control"]
    },
    "nodegoat": {
        "name": "NodeGoat",
        "full_name": "OWASP NodeGoat",
        "category": "Web",
        "stack": "Node.js / Express / MongoDB",
        "url": "http://localhost:4000",
        "container": "nodegoat",
        "difficulty": "Intermediate",
        "first_start_eta": "~2-3 min (first build)",
        "description": "OWASP Top 10 shown in a modern JavaScript stack — the same stack behind most real-world bug bounty targets today.",
        "focus": ["NoSQL injection", "Insecure session management", "Broken access control in Express apps"]
    },
    "mutillidae": {
        "name": "Mutillidae II",
        "full_name": "OWASP Mutillidae II",
        "category": "Web",
        "stack": "PHP / MySQL",
        "url": "http://localhost:8084/mutillidae",
        "container": "mutillidae_lab",
        "difficulty": "Beginner",
        "first_start_eta": "~1 min (image pull)",
        "description": "An older but still widely-referenced app (common in OSCP-style prep) with 40+ vulnerabilities bundled into a single target.",
        "focus": ["Broad OWASP Top 10 coverage", "Quick single-target practice"]
    },
    "bwapp": {
        "name": "bWAPP",
        "full_name": "buggy Web Application",
        "category": "Web",
        "stack": "PHP / MySQL",
        "url": "http://localhost:8086/install.php",
        "container": "bwapp_lab",
        "difficulty": "Beginner to Intermediate",
        "first_start_eta": "~1 min (image pull)",
        "description": "The largest single-app vulnerability catalog on this list — over 100 vulnerability categories including some rarely-covered classes.",
        "focus": ["LDAP injection", "XXE", "HTML5 storage abuse", "100+ bug classes"]
    },
    "xvwa": {
        "name": "XVWA",
        "full_name": "Xtreme Vulnerable Web Application",
        "category": "Web",
        "stack": "PHP / MySQL",
        "url": "http://localhost:8087/xvwa",
        "container": "xvwa",
        "difficulty": "Intermediate",
        "first_start_eta": "~1 min (image pull)",
        "description": "A less actively maintained lab, but fully one-click now via a self-contained LAMP image — no manual DB setup needed beyond the in-app 'Setup / Reset' button on first visit. Image is linux/amd64 only, so it'll run under emulation (slower) on Apple Silicon Macs.",
        "focus": ["General OWASP Top 10", "Legacy-style challenges"]
    },
    "railsgoat": {
        "name": "RailsGoat",
        "full_name": "OWASP RailsGoat",
        "category": "Web",
        "stack": "Ruby on Rails",
        "url": "http://localhost:3001",
        "container": "railsgoat",
        "difficulty": "Intermediate",
        "first_start_eta": "~2-3 min (first build)",
        "description": "NodeGoat's Rails counterpart — useful if you're testing Rails-based targets, which have their own historical bug patterns.",
        "focus": ["Mass assignment (Rails' signature historical bug class)", "Insecure direct object references"]
    },
}

# ---------------------------------------------------------------------------
# Background job engine — see module docstring for why this exists.
# ---------------------------------------------------------------------------
JOBS = {}
JOBS_LOCK = threading.Lock()
MAX_LOG_LINES = 300
JOB_TIMEOUT_SECONDS = 1800  # 30 min hard ceiling per action, doesn't block HTTP


def _set_job(key, **fields):
    with JOBS_LOCK:
        job = JOBS.setdefault(key, {"status": "idle", "action": None, "lines": []})
        job.update(fields)
        job["updated"] = time.time()


def _append_line(key, line):
    if not line:
        return
    with JOBS_LOCK:
        job = JOBS.setdefault(key, {"status": "running", "action": None, "lines": []})
        job["lines"].append(line)
        if len(job["lines"]) > MAX_LOG_LINES:
            job["lines"] = job["lines"][-MAX_LOG_LINES:]
        job["updated"] = time.time()


def _job_snapshot(key, tail=20):
    with JOBS_LOCK:
        job = JOBS.get(key)
        if not job:
            return {"status": "idle", "action": None, "lines": []}
        return {"status": job["status"], "action": job["action"], "lines": job["lines"][-tail:]}


def _is_busy(key):
    with JOBS_LOCK:
        job = JOBS.get(key)
        return bool(job and job["status"] in ("queued", "running"))


def run_script_background(action, lab_key):
    """Runs setup_all_labs.sh in a background thread, streaming output into JOBS
    as it happens instead of buffering it until the whole thing is done."""
    _set_job(lab_key, status="running", action=action, lines=[])
    try:
        proc = subprocess.Popen(
            ["bash", SCRIPT_PATH, action, lab_key],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
        )
        for line in proc.stdout:
            _append_line(lab_key, line.rstrip("\n"))
        try:
            returncode = proc.wait(timeout=JOB_TIMEOUT_SECONDS)
        except subprocess.TimeoutExpired:
            proc.kill()
            _append_line(lab_key, "Timed out after 30 min — check `docker ps` / `docker logs` manually.")
            _set_job(lab_key, status="failed")
            return
        _set_job(lab_key, status="success" if returncode == 0 else "failed")
    except FileNotFoundError:
        _append_line(lab_key, f"Script not found at {SCRIPT_PATH}. Set LAB_SCRIPT_PATH env var.")
        _set_job(lab_key, status="failed")
    except Exception as e:
        _append_line(lab_key, f"Unexpected error: {e}")
        _set_job(lab_key, status="failed")


def docker_running_containers():
    """Return a set of running container names."""
    try:
        result = subprocess.run(
            ["docker", "ps", "--format", "{{.Names}}"],
            capture_output=True, text=True, timeout=15
        )
        return set(line.strip() for line in result.stdout.splitlines() if line.strip())
    except Exception:
        return set()


@app.route("/")
def index():
    return render_template("index.html")


@app.errorhandler(Exception)
def handle_error(e):
    tb = traceback.format_exc()
    print("\n===== ERROR =====\n" + tb + "==================\n")
    return (
        "<h2>LabForge crashed — see terminal for full traceback</h2>"
        f"<pre style='white-space:pre-wrap;color:#f66;background:#111;padding:16px'>{tb}</pre>",
        500,
    )


@app.route("/api/labs")
def api_labs():
    return jsonify(LABS)


@app.route("/api/status")
def api_status():
    running = docker_running_containers()
    status = {}
    for key, meta in LABS.items():
        container = meta["container"]
        # crAPI and NodeGoat use compose with multiple containers; prefix match
        is_up = any(c == container or c.startswith(container) for c in running)
        status[key] = "running" if is_up else "stopped"
    return jsonify(status)


@app.route("/api/job/<lab_key>")
def api_job(lab_key):
    return jsonify(_job_snapshot(lab_key))


@app.route("/api/start/<lab_key>", methods=["POST"])
def api_start(lab_key):
    if lab_key != "all" and lab_key not in LABS:
        return jsonify({"ok": False, "message": "Unknown lab"}), 404
    if lab_key != "all" and _is_busy("all"):
        return jsonify({"ok": False, "message": "Engage All is already running — wait for it to finish."}), 409
    if _is_busy(lab_key):
        return jsonify({"ok": False, "message": "Already in progress."}), 409
    _set_job(lab_key, status="queued", action="start", lines=[])
    threading.Thread(target=run_script_background, args=("start", lab_key), daemon=True).start()
    return jsonify({"ok": True, "queued": True})


@app.route("/api/stop/<lab_key>", methods=["POST"])
def api_stop(lab_key):
    if lab_key != "all" and lab_key not in LABS:
        return jsonify({"ok": False, "message": "Unknown lab"}), 404
    if _is_busy(lab_key):
        return jsonify({"ok": False, "message": "Already in progress."}), 409
    _set_job(lab_key, status="queued", action="stop", lines=[])
    threading.Thread(target=run_script_background, args=("stop", lab_key), daemon=True).start()
    return jsonify({"ok": True, "queued": True})


if __name__ == "__main__":
    template_file = BASE_DIR / "templates" / "index.html"
    if not template_file.exists():
        print(f"[!] WARNING: {template_file} not found.")
        print(f"    Expected folder layout:")
        print(f"    {BASE_DIR}/app.py")
        print(f"    {BASE_DIR}/templates/index.html")
        print(f"    Fix the folder structure and restart.")
    if not Path(SCRIPT_PATH).exists():
        print(f"[!] WARNING: {SCRIPT_PATH} not found.")
        print(f"    Start/Stop buttons will fail until this is fixed.")
        print(f"    Either place setup_all_labs.sh next to app.py, or run with:")
        print(f"    LAB_SCRIPT_PATH=/full/path/to/setup_all_labs.sh python3 app.py")
    # threaded=True is the other half of the fix: without it, Flask's dev
    # server handles one request at a time, so a slow docker pull would
    # freeze /api/status and every other lab's toggle too.
    app.run(host="0.0.0.0", port=7070, debug=False, threaded=True)
