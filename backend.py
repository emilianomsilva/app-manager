"""Client for the Nim backend (JSON over stdio).

The backend is a small Nim binary that collects installed applications and
performs management actions. Requests and responses are line-delimited JSON
objects:

    {"id": 1, "method": "list_apps", "params": {}}
    {"id": 1, "ok": true, "result": [...]}
    {"id": 1, "ok": false, "error": {"code": "not_found", "path": "..."}}

The Qt UI never talks to the backend directly: it calls the helpers below,
which serialize requests on a pipe and keep the UI thread free.
"""

import json
import os
import shutil
import subprocess
import threading
from dataclasses import dataclass

KINDS = ("apt", "snap", "flatpak", "appimage", "manual")

FIELDS = ("kind", "name", "detail", "source", "path", "desktop")


@dataclass
class App:
    """A single installed application, regardless of its package manager."""

    kind: str
    name: str
    detail: str = ""   # version, tag, or other extra information
    source: str = ""   # origin: path, Flatpak ID, apt, etc.
    path: str = ""     # executable / AppImage file / action target
    desktop: str = ""  # integrated .desktop file (AppImages only)


class BackendError(RuntimeError):
    """An error reported by the backend, with a machine-readable code."""

    def __init__(self, code, **data):
        self.code = code
        self.data = data
        detail = data.get("err") or data.get("path") or data.get("name") or ""
        super().__init__(f"{code}: {detail}" if detail else code)


def core_candidates():
    """Possible locations of the backend binary, most specific first."""
    env = os.environ.get("APP_MANAGER_CORE")
    if env:
        yield env
    here = os.path.dirname(os.path.abspath(__file__))
    yield os.path.join(here, "app-manager-core")
    yield os.path.expanduser("~/.local/bin/app-manager-core")
    found = shutil.which("app-manager-core")
    if found:
        yield found


def core_path():
    """Locate the Nim backend binary, or None when it is not installed."""
    for candidate in core_candidates():
        if candidate and os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return None


class Backend:
    """Thread-safe client for the backend process.

    A dedicated reader thread matches responses to waiting callers by id, so
    long requests (system scans) never block requests issued elsewhere.
    """

    def __init__(self, executable=None):
        exe = executable or core_path()
        if not exe:
            raise RuntimeError(
                "backend core not found; build it with `nim c -d:release "
                "--threads:on -o:app-manager-core core/app_manager_core.nim` "
                "or set APP_MANAGER_CORE"
            )
        self._proc = subprocess.Popen(
            [exe],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        self._lock = threading.Lock()
        self._pending = {}
        self._next_id = 0
        self._reader = threading.Thread(target=self._read_loop, daemon=True)
        self._reader.start()

    def _read_loop(self):
        for line in self._proc.stdout:
            line = line.strip()
            if not line:
                continue
            try:
                response = json.loads(line)
            except ValueError:
                continue
            with self._lock:
                entry = self._pending.get(response.get("id"))
            if entry is not None:
                entry[1] = response
                entry[0].set()
        # EOF: fail every waiter so no caller hangs forever.
        with self._lock:
            pending, self._pending = self._pending, {}
        for entry in pending.values():
            entry[1] = {"ok": False, "error": {"code": "backend_gone"}}
            entry[0].set()

    def call(self, method, **params):
        with self._lock:
            if self._proc.poll() is not None:
                raise BackendError("backend_gone")
            self._next_id += 1
            request_id = self._next_id
            event = threading.Event()
            entry = [event, None]
            self._pending[request_id] = entry
            payload = json.dumps(
                {"id": request_id, "method": method, "params": params}
            )
            try:
                self._proc.stdin.write(payload + "\n")
                self._proc.stdin.flush()
            except OSError:
                self._pending.pop(request_id, None)
                raise BackendError("backend_gone")
        event.wait()
        with self._lock:
            self._pending.pop(request_id, None)
        response = entry[1] or {"ok": False, "error": {"code": "backend_gone"}}
        if not response.get("ok"):
            error = dict(response.get("error") or {})
            code = error.pop("code", "unknown")
            raise BackendError(code, **error)
        return response.get("result")

    def close(self):
        proc = self._proc
        if proc.poll() is None:
            try:
                proc.stdin.write(
                    json.dumps({"id": 0, "method": "shutdown", "params": {}}) + "\n"
                )
                proc.stdin.flush()
            except OSError:
                pass
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                proc.terminate()
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()


# ---------------------------------------------------------------------------
# Shared backend instance and convenience wrappers
# ---------------------------------------------------------------------------

_backend = None
_backend_lock = threading.Lock()


def get_backend():
    global _backend
    with _backend_lock:
        if _backend is None:
            _backend = Backend()
        return _backend


def shutdown():
    """Stop the backend process (idempotent)."""
    global _backend
    with _backend_lock:
        if _backend is not None:
            _backend.close()
            _backend = None


def _app_dict(app):
    return {field: getattr(app, field) for field in FIELDS}


def list_apps():
    """Collect every installed application via the Nim backend."""
    return [App(**item) for item in get_backend().call("list_apps")]


def open_app(app):
    get_backend().call("open_app", app=_app_dict(app))


def remove_app(app):
    get_backend().call("remove_app", app=_app_dict(app))


def rename_appimage(app, new_name):
    return bool(
        get_backend().call(
            "rename_appimage", app=_app_dict(app), new_name=new_name
        )
    )


def update_appimage(app):
    get_backend().call("update_appimage", app=_app_dict(app))
