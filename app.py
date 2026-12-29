"""The website: projects (one song each, with a reference recording) and saved attempts.

Run it with:
    .venv/bin/python app.py
then open http://127.0.0.1:8000
"""

import os
import secrets
import uuid
from collections import OrderedDict
from dataclasses import astuple, dataclass
from datetime import datetime, timedelta
from pathlib import Path

from flask import Flask, abort, redirect, render_template, request, send_from_directory, session, url_for
from werkzeug.utils import secure_filename

from comparison import Comparison, compare
from scoring import Part, Settings, final_score
from storage import Attempt, Recording, Store, User, clean_title
from timing import Timing, describe_drift, describe_tempo, measure_timing
from transcription import MIDI_SUFFIXES, get_model, transcribe

ROOT = Path(__file__).resolve().parent
DATA = ROOT / "data"  # database and recordings; ignored by git

# Recordings are stored and played back under the name they came with, so only
# take file types that are audio, or MIDI.
AUDIO_SUFFIXES = {".wav", ".m4a", ".mp3", ".aiff", ".aif", ".flac", ".ogg", ".oga", ".webm", ".mp4", ".caf"}

MAX_CACHED_RESULTS = 256


def secret_key() -> str:
    """Key that signs the settings cookie. Kept in a local file so it survives restarts."""
    if os.environ.get("SECRET_KEY"):
        return os.environ["SECRET_KEY"]
    f = ROOT / ".flask_secret"
    if not f.exists():
        f.write_text(secrets.token_hex(32))
    return f.read_text().strip()


class UploadError(Exception):
    """Something the user can fix about the recording they sent. The message is shown on the page."""


@dataclass
class Result:
    """One attempt scored against its project's reference with one set of settings."""
    comparison: Comparison
    timing: Timing
    score: float
    parts: list[Part]
    fell_back: bool


def safe_next(target: str | None) -> str | None:
    """Only follow a "next" link that stays on this site."""
    if target and target.startswith("/") and not target.startswith("//") and "\\" not in target:
        return target
    return None


def when(iso: str | None) -> str:
    """A stored timestamp as "Today, 2:05 PM", "Yesterday", "Dec 28", or "Dec 28, 2025" for another year.

    "Today" is judged by this computer's clock and time zone.
    """
    if not iso:
        return ""
    d, today = datetime.fromisoformat(iso).astimezone(), datetime.now().astimezone().date()
    if d.date() == today:
        return f"Today, {d.hour % 12 or 12}:{d:%M %p}"
    if d.date() == today - timedelta(days=1):
        return "Yesterday"
    return f"{d:%b} {d.day}" + (f", {d.year}" if d.year != today.year else "")


def when_exactly(iso: str | None) -> str:
    """The full date and time, shown when the pointer rests on a short one."""
    if not iso:
        return ""
    d = datetime.fromisoformat(iso).astimezone()
    return f"{d:%b} {d.day}, {d.year}, {d.hour % 12 or 12}:{d:%M %p}"


def create_app(data_dir: Path | None = None, transcribe_fn=transcribe, secret: str | None = None) -> Flask:
    """Build the site. Tests pass their own folder and a stand-in for the transcriber."""
    app = Flask(__name__)
    app.secret_key = secret or secret_key()
    app.config["MAX_CONTENT_LENGTH"] = 200 * 1024 * 1024  # 200 MB per request
    app.config["SESSION_COOKIE_SAMESITE"] = "Lax"
    app.jinja_env.filters["when"] = when
    app.jinja_env.filters["when_exactly"] = when_exactly

    store = Store(data_dir or DATA)
    app.store = store
    cache: OrderedDict[tuple, Result] = OrderedDict()

    def current_user() -> User:
        """The one place that says who is using the site.

        Until sign-in exists, everyone is the built-in local user. Every page and
        download goes through this, so adding sign-in means changing only here.
        """
        return store.local_user()

    def current_settings() -> Settings:
        """Settings live in the browser cookie until there are accounts."""
        return Settings.from_dict(session.get("settings", {}))

    def save_recording(user: User, field: str, label: str) -> int:
        """Store the uploaded file in form field `field`, transcribe it, and return the recording's id."""
        upload = request.files.get(field)
        if upload is None or not upload.filename:
            raise UploadError(f"Please record or choose a file for {label}.")
        suffix = Path(secure_filename(upload.filename)).suffix.lower() or ".wav"
        if suffix in MIDI_SUFFIXES:
            suffix = ".mid"   # the upload is then also the MIDI file we keep
        elif suffix not in AUDIO_SUFFIXES:
            raise UploadError(f"{upload.filename} is not a kind of file this site can read. Use WAV, M4A, MP3, AIFF or MIDI.")
        name = uuid.uuid4().hex
        audio_path, midi_path = store.files / f"{name}{suffix}", store.files / f"{name}.mid"
        upload.save(audio_path)
        try:
            t = transcribe_fn(audio_path, midi_path)
        except Exception:  # unreadable file, unsupported format, etc.
            app.logger.exception("Could not transcribe %s", audio_path.name)   # details stay in the server log
            audio_path.unlink(missing_ok=True)
            midi_path.unlink(missing_ok=True)
            raise UploadError(f"Could not read {label} ({upload.filename}). It may be damaged, or not a real recording.")
        return store.add_recording(user.id, upload.filename, audio_path.name, midi_path.name, t.notes,
                                   t.audio_length, t.seconds_taken, t.silence_start, t.silence_end)

    def result_for(reference: Recording, attempt_recording: Recording, s: Settings) -> Result:
        """Score an attempt against the reference. Lining up two long takes is slow, so results are remembered.

        Recordings never change once saved, so the pair of ids plus the settings is
        enough to know a remembered result is still right. The memory is emptied
        when the site restarts, which is also when the scoring code can change.
        """
        key = (reference.id, attempt_recording.id, astuple(s))
        if key in cache:
            cache.move_to_end(key)
            return cache[key]
        c = compare(reference.notes, attempt_recording.notes, s.min_loudness, s.octave_ok, s.reference_min_loudness)
        t = measure_timing(c, s.rhythm_tolerance)
        score, parts, fell_back = final_score(c, t, s)
        cache[key] = Result(c, t, score, parts, fell_back)
        if len(cache) > MAX_CACHED_RESULTS:
            cache.popitem(last=False)
        return cache[key]

    def project_or_404(user: User, project_id: int):
        project = store.get_project(user.id, project_id)
        if project is None:
            abort(404)
        return project

    def attempt_or_404(user: User, project_id: int, attempt_id: int) -> Attempt:
        attempt = store.get_attempt(user.id, project_id, attempt_id)
        if attempt is None:
            abort(404)
        return attempt

    def make_overview(rows: list[tuple[Attempt, Result]]) -> dict | None:
        """Best, latest and improvement for the top of the project page. Rows are newest first.

        Improvement is the latest score minus the first, in the whole percents shown on the
        page so that the sums add up. All scores use the current settings.
        """
        if not rows:
            return None
        scored = [(a, round(100 * r.score)) for a, r in rows]
        (latest, latest_score), (first, first_score) = scored[0], scored[-1]
        best, _ = max(rows, key=lambda row: row[1].score)
        best_score = max(score for _, score in scored)
        return {
            "best": best_score, "best_title": best.title,
            "latest_is_best": latest_score == best_score,   # then the page shows one figure, not the same one twice
            "latest": latest_score, "latest_title": latest.title,
            "change": latest_score - first_score if len(rows) > 1 else None, "first_title": first.title,
        }

    def project_page(user: User, project, error: str | None = None, status: int = 200):
        s = current_settings()
        reference = store.get_recording(user.id, project.reference_id)
        rows = []
        for a in store.list_attempts(user.id, project.id):
            rows.append((a, result_for(reference, store.get_recording(user.id, a.recording_id), s)))
        return render_template("project.html", project=project, reference=reference, rows=rows, overview=make_overview(rows),
                               settings=s, error=error), status

    @app.context_processor
    def side_menu() -> dict:
        """What the side menu on every page needs: the user's projects with their attempts, and where we are."""
        user = current_user()
        menu = [(p, store.list_attempts(user.id, p.id)) for p in store.list_projects(user.id)]
        # Where Settings goes back to: this page, or on the settings page itself wherever the user came from.
        # A page that answers a form (an upload that failed) has no address of its own to return to.
        if request.endpoint == "settings_page":
            back = safe_next(request.args.get("next"))
        else:
            back = request.path if request.method == "GET" else None
        return {"menu": menu, "here": request.view_args or {}, "settings_back": back}

    # projects

    @app.get("/")
    def index():
        return render_template("index.html", projects=store.list_projects(current_user().id))

    @app.get("/projects/new")
    def new_project():
        return render_template("project_new.html", title="", error=None)

    @app.post("/projects/order")
    def arrange_projects():
        """Called by the side menu when the user drags a project. Body: {"order": [project ids, first to last]}."""
        body = request.get_json(silent=True)
        order = body.get("order") if isinstance(body, dict) else None
        if not isinstance(order, list) or not all(type(i) is int for i in order):
            abort(400)
        store.arrange_projects(current_user().id, order)
        return "", 204

    @app.post("/projects")
    def create_project():
        user = current_user()
        title = clean_title(request.form.get("title"))
        try:
            if not title:
                raise UploadError("Please give the project a title.")
            reference_id = save_recording(user, "reference", "the reference recording")
            if not store.get_recording(user.id, reference_id).notes:
                store.discard_recording(user.id, reference_id)
                raise UploadError("No notes were found in the reference recording. Please try another one.")
        except UploadError as exc:
            return render_template("project_new.html", title=title, error=str(exc)), 400
        return redirect(url_for("show_project", project_id=store.create_project(user.id, title, reference_id)))

    @app.get("/projects/<int:project_id>")
    def show_project(project_id: int):
        user = current_user()
        return project_page(user, project_or_404(user, project_id))

    @app.post("/projects/<int:project_id>/rename")
    def rename_project(project_id: int):
        user = current_user()
        project_or_404(user, project_id)
        title = clean_title(request.form.get("title"))
        if title:  # an empty title keeps the old one
            store.rename_project(user.id, project_id, title)
        return redirect(url_for("show_project", project_id=project_id))

    @app.post("/projects/<int:project_id>/delete")
    def delete_project(project_id: int):
        user = current_user()
        project_or_404(user, project_id)
        store.delete_project(user.id, project_id)
        return redirect(url_for("index"))

    # attempts

    @app.post("/projects/<int:project_id>/attempts")
    def create_attempt(project_id: int):
        user = current_user()
        project = project_or_404(user, project_id)
        try:
            recording_id = save_recording(user, "student", "your recording")
        except UploadError as exc:
            return project_page(user, project, error=str(exc), status=400)
        attempt = store.add_attempt(user.id, project_id, recording_id)
        return redirect(url_for("show_attempt", project_id=project_id, attempt_id=attempt.id))

    @app.get("/projects/<int:project_id>/attempts/<int:attempt_id>")
    def show_attempt(project_id: int, attempt_id: int):
        user = current_user()
        project = project_or_404(user, project_id)
        attempt = attempt_or_404(user, project_id, attempt_id)
        s = current_settings()
        reference = store.get_recording(user.id, project.reference_id)
        recording = store.get_recording(user.id, attempt.recording_id)
        r = result_for(reference, recording, s)
        return render_template(
            "attempt.html",
            project=project,
            attempt=attempt,
            recordings=[("Your recording", recording), ("Reference recording", reference)],
            comparison=r.comparison,
            timing=r.timing,
            tempo_text=describe_tempo(r.timing.tempo_percent),
            drift_text=describe_drift(r.timing),
            settings=s,
            score=r.score,
            parts=r.parts,
            fell_back=r.fell_back,
        )

    @app.post("/projects/<int:project_id>/attempts/<int:attempt_id>/rename")
    def rename_attempt(project_id: int, attempt_id: int):
        user = current_user()
        attempt_or_404(user, project_id, attempt_id)
        store.rename_attempt(user.id, project_id, attempt_id, clean_title(request.form.get("title")))
        return redirect(url_for("show_attempt", project_id=project_id, attempt_id=attempt_id))

    @app.post("/projects/<int:project_id>/attempts/<int:attempt_id>/delete")
    def delete_attempt(project_id: int, attempt_id: int):
        user = current_user()
        attempt_or_404(user, project_id, attempt_id)
        store.delete_attempt(user.id, project_id, attempt_id)
        return redirect(url_for("show_project", project_id=project_id))

    # recordings

    @app.get("/recordings/<int:recording_id>/<kind>")
    def recording_file(recording_id: int, kind: str):
        """The audio (played on the page) or the MIDI file (downloaded) of one of the user's recordings."""
        recording = store.get_recording(current_user().id, recording_id)
        if recording is None or kind not in ("audio", "midi"):
            abort(404)
        if kind == "audio" and not recording.has_audio:
            abort(404)
        if kind == "audio":
            return send_from_directory(store.files, recording.audio_file)
        return send_from_directory(store.files, recording.midi_file, as_attachment=True,
                                   download_name=Path(recording.filename).stem + ".mid")

    # settings

    @app.get("/settings")
    def settings_page():
        return render_template("settings.html", s=current_settings(), next=safe_next(request.args.get("next")))

    @app.post("/settings")
    def save_settings():
        form = request.form
        s = Settings.from_dict(
            {
                "include_notes": "include_notes" in form,
                "include_rhythm": "include_rhythm" in form,
                "include_tempo": "include_tempo" in form,
                "octave_ok": "octave_ok" in form,
                "rhythm_tolerance_ms": form.get("rhythm_tolerance_ms"),
                "min_loudness": form.get("min_loudness"),
                "reference_min_loudness": form.get("reference_min_loudness"),
            }
        )
        session["settings"] = s.to_dict()
        return redirect(safe_next(form.get("next")) or url_for("index"))

    @app.get("/settings/reset")
    def reset_settings():
        session.pop("settings", None)
        return redirect(url_for("settings_page", next=safe_next(request.args.get("next"))))

    return app


if __name__ == "__main__":
    get_model()  # load once at startup so the first upload is not slow
    create_app().run(host="127.0.0.1", port=8000, debug=False)
