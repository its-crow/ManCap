"""ManCap install, update, and uninstall control center for VISE scripts."""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import sys
import webbrowser
from datetime import datetime, timezone
from pathlib import Path
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

APP_VERSION = "0.6.0"
APPDATA = Path(os.environ.get("APPDATA", Path.home()))
STATE_DIR = APPDATA / "ManCap"
MANIFEST_DIR = STATE_DIR / "installs"
MOD_NAME = "mancap.luau"
MOD_RELATIVE = Path("scripts") / MOD_NAME
SUPPORTED_BUILD = "1.0.2.1"
VISE_RELEASES_URL = "https://github.com/letilav0/VISE/releases/latest"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def payload_path() -> Path:
    base = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[1]))
    return base / "payload" / MOD_NAME


def read_mod_version(path: Path) -> str | None:
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except OSError:
        return None
    match = re.search(r'BUILD_ID\s*=\s*["\']([^"\']+)["\']', text)
    return match.group(1) if match else None


def manifest_path(runner: Path) -> Path:
    key = hashlib.sha256(str(runner.resolve()).casefold().encode("utf-8")).hexdigest()[:16]
    return MANIFEST_DIR / f"{key}.json"


def find_vise(runner_dir: Path) -> tuple[bool, str]:
    loader = any((runner_dir / "plugins" / name).is_file() for name in ("vise-luau.asi", "vise-luau.dll"))
    missing = []
    if not loader:
        missing.append("plugins/vise-luau.asi")
    if not (runner_dir / "vise.ini").is_file():
        missing.append("vise.ini")
    if not (runner_dir / "scripts").is_dir():
        missing.append("scripts/")
    if missing:
        return False, "VISE is not fully installed beside this runner. Missing: " + ", ".join(missing)
    return True, "VISE Luau loader, config, and scripts folder found."


def detect_target(exe: Path) -> str:
    candidates = (exe.parent / "installed-version.txt", exe.parent.parent / "installed-version.txt")
    version_file = next((item for item in candidates if item.is_file()), None)
    if version_file:
        try:
            version = version_file.read_text(encoding="utf-8", errors="ignore").strip()
        except OSError:
            version = ""
        if version == "0.9.1":
            return "LMB 0.9.1 (Americas Launcher)"
        if version:
            return f"LMB {version}"
    parent = str(exe.parent).casefold()
    if "larp-more-better" in parent or (exe.parent / "larp-launcher.exe").exists():
        return "LMB"
    return "LARP-compatible GTA VI runner"


class Installer(tk.Tk):
    def __init__(self) -> None:
        super().__init__()
        self.title("ManCap Control Center")
        self.geometry("860x650")
        self.minsize(760, 560)
        self.runner = tk.StringVar()
        self.target = tk.StringVar(value="Select the exact larp.exe used to start GTA VI.")
        self.status = tk.StringVar(value="Choose a runner, then check setup or install ManCap.")
        self.version_summary = tk.StringVar(value=f"Installer / updater v{APP_VERSION} | Installed ManCap: unknown")
        self.report_lines: list[str] = []
        self._build_ui()
        self._start_report("Ready")
        self._log_step(None, "Installer / updater", f"Version {APP_VERSION}")

    def _build_ui(self) -> None:
        style = ttk.Style(self)
        try:
            style.theme_use("clam")
        except tk.TclError:
            pass
        style.configure("TFrame", background="#f3f6f9")
        style.configure("TLabel", background="#f3f6f9", foreground="#243447", font=("Segoe UI", 10))
        style.configure("TLabelframe", background="#f3f6f9", foreground="#243447")
        style.configure("TLabelframe.Label", background="#f3f6f9", foreground="#243447", font=("Segoe UI", 10, "bold"))
        style.configure("TButton", padding=(10, 6), font=("Segoe UI", 9))
        style.configure("Primary.TButton", padding=(12, 7), font=("Segoe UI", 9, "bold"))

        root = ttk.Frame(self, padding=18)
        root.pack(fill="both", expand=True)

        header = tk.Frame(root, bg="#14283d", padx=18, pady=14)
        header.pack(fill="x")
        tk.Label(header, text="ManCap", bg="#14283d", fg="#f4f8fb", font=("Segoe UI", 24, "bold")).pack(anchor="w")
        tk.Label(
            header,
            text="GTA VI NPC control mod  •  Install, update, verify, or remove",
            bg="#14283d",
            fg="#bdd0df",
            font=("Segoe UI", 10),
        ).pack(anchor="w", pady=(2, 0))

        version_box = ttk.LabelFrame(root, text="Version status", padding=(12, 8))
        version_box.pack(fill="x", pady=(12, 8))
        ttk.Label(version_box, textvariable=self.version_summary, font=("Segoe UI", 10, "bold")).pack(anchor="w")
        ttk.Label(version_box, text="The installed version is read from scripts/mancap.luau. The updater compares file hashes before replacing it.").pack(anchor="w", pady=(3, 0))

        area = ttk.LabelFrame(root, text="Runner and setup", padding=12)
        area.pack(fill="x", pady=(0, 8))
        ttk.Label(area, text="Choose the exact runner executable you use to launch GTA VI.").grid(row=0, column=0, columnspan=2, sticky="w")
        ttk.Entry(area, textvariable=self.runner).grid(row=1, column=0, sticky="ew", pady=(6, 8))
        ttk.Button(area, text="Choose runner .exe…", command=self._choose_runner).grid(row=1, column=1, padx=(8, 0))
        ttk.Label(area, text="Detected runtime").grid(row=2, column=0, sticky="w", pady=(2, 2))
        ttk.Entry(area, textvariable=self.target, state="readonly").grid(row=3, column=0, columnspan=2, sticky="ew")
        area.columnconfigure(0, weight=1)

        row = ttk.Frame(root)
        row.pack(fill="x", pady=(2, 8))
        ttk.Button(row, text="Check setup", command=self._check).pack(side="left")
        ttk.Button(row, text="Install / Update", style="Primary.TButton", command=self._install).pack(side="left", padx=(8, 0))
        ttk.Button(row, text="Uninstall", command=self._uninstall).pack(side="left", padx=(8, 0))
        ttk.Button(row, text="How to install VISE", command=self._vise_help).pack(side="left", padx=(8, 0))

        report_frame = ttk.LabelFrame(root, text="Verbose process report", padding=8)
        report_frame.pack(fill="both", expand=True, pady=(2, 8))
        self.report = tk.Text(
            report_frame,
            height=12,
            wrap="word",
            state="disabled",
            font=("Consolas", 9),
            background="#fbfcfd",
            foreground="#273849",
            relief="flat",
            padx=8,
            pady=7,
        )
        scroll = ttk.Scrollbar(report_frame, orient="vertical", command=self.report.yview)
        self.report.configure(yscrollcommand=scroll.set)
        self.report.pack(side="left", fill="both", expand=True)
        scroll.pack(side="right", fill="y")
        self.report.tag_configure("ok", foreground="#147d4b")
        self.report.tag_configure("fail", foreground="#b42318")
        self.report.tag_configure("info", foreground="#526477")
        self.report.tag_configure("warn", foreground="#9a6700")

        tools = ttk.LabelFrame(root, text="Tools", padding=(10, 7))
        tools.pack(fill="x", pady=(0, 8))
        ttk.Button(tools, text="Open scripts folder", command=self._open_scripts).pack(side="left")
        ttk.Button(tools, text="Copy report", command=self._copy_report).pack(side="left", padx=(8, 0))
        ttk.Button(tools, text="Open report log", command=self._open_report).pack(side="left", padx=(8, 0))
        ttk.Button(tools, text="Open VISE releases", command=lambda: webbrowser.open(VISE_RELEASES_URL)).pack(side="left", padx=(8, 0))

        ttk.Label(root, textvariable=self.status, wraplength=810, font=("Segoe UI", 9, "bold")).pack(anchor="w")
        ttk.Label(
            root,
            text="ManCap manages only scripts/mancap.luau and its own install record. It does not replace VISE or modify game saves.",
            wraplength=810,
        ).pack(anchor="w", pady=(5, 0))

    @property
    def log_path(self) -> Path:
        return STATE_DIR / "ManCapInstaller.log"

    def _start_report(self, title: str) -> None:
        self.report_lines = []
        self.report.configure(state="normal")
        self.report.delete("1.0", "end")
        self.report.configure(state="disabled")
        self._log_step(None, "Process", f"{title} — {datetime.now().astimezone().strftime('%Y-%m-%d %H:%M:%S %Z')}")

    def _log_step(self, passed: bool | None, label: str, detail: str) -> None:
        mark = "✓" if passed is True else ("✕" if passed is False else "•")
        tag = "ok" if passed is True else ("fail" if passed is False else "info")
        line = f"{mark} {label}: {detail}"
        self.report_lines.append(line)
        try:
            STATE_DIR.mkdir(parents=True, exist_ok=True)
            with self.log_path.open("a", encoding="utf-8") as stream:
                stream.write(line + "\n")
        except OSError:
            pass
        self.report.configure(state="normal")
        self.report.insert("end", line + "\n", tag)
        self.report.configure(state="disabled")
        self.report.see("end")
        self.update_idletasks()

    def _refresh_versions(self, exe: Path | None = None) -> None:
        package = read_mod_version(payload_path())
        installed = "not installed"
        if exe is not None:
            installed_path = exe.parent / MOD_RELATIVE
            detected = read_mod_version(installed_path)
            if detected:
                installed = f"v{detected}"
            elif installed_path.exists():
                installed = "present, version unreadable"
        available = f"v{package}" if package else "payload unavailable"
        self.version_summary.set(f"Installer / updater v{APP_VERSION}  |  Available ManCap {available}  |  Installed ManCap {installed}")

    def _choose_runner(self) -> None:
        chosen = filedialog.askopenfilename(
            title="Select the runner used to launch the game",
            filetypes=[("Runner executable", "*.exe"), ("All files", "*.*")],
        )
        if chosen:
            self.runner.set(chosen)
            self.target.set(detect_target(Path(chosen)))
            self._check()

    def _selected(self) -> Path | None:
        raw = self.runner.get().strip().strip('"')
        if not raw:
            messagebox.showwarning("Choose your runner", "Select the larp.exe you normally use to launch GTA VI.")
            return None
        exe = Path(raw)
        if not exe.is_file() or exe.suffix.casefold() != ".exe":
            messagebox.showerror("Runner not found", "Select an existing runner executable, usually larp.exe.")
            return None
        return exe.resolve()

    def _check(self) -> bool:
        self._start_report("Setup and installed version check")
        exe = self._selected()
        if exe is None:
            self._log_step(False, "Runner", "No valid runner was selected.")
            self.status.set("Check failed: choose a valid larp.exe.")
            return False
        self.target.set(detect_target(exe))
        self._refresh_versions(exe)
        self._log_step(True, "Runner", str(exe))

        loader = any((exe.parent / "plugins" / name).is_file() for name in ("vise-luau.asi", "vise-luau.dll"))
        config = (exe.parent / "vise.ini").is_file()
        scripts = (exe.parent / "scripts").is_dir()
        self._log_step(loader, "VISE Luau loader", "Found" if loader else "Missing plugins/vise-luau.asi or vise-luau.dll")
        self._log_step(config, "VISE config", "Found vise.ini" if config else "Missing vise.ini beside runner")
        self._log_step(scripts, "Scripts folder", "Found" if scripts else "Missing scripts/ beside runner")

        files = (exe.parent / "BUILD.txt", exe.parent / "version.json", exe.parent / "installed-version.txt", exe.parent.parent / "BUILD.txt")
        try:
            build_text = next((p.read_text(encoding="utf-8", errors="ignore") for p in files if p.is_file()), "")
        except OSError as exc:
            build_text = ""
            self._log_step(False, "Game build read", str(exc))
        build_ok = SUPPORTED_BUILD in build_text
        self._log_step(True if build_ok else None, "Game build", f"{SUPPORTED_BUILD} identified" if build_ok else f"Not confirmed; expected {SUPPORTED_BUILD}")

        source = payload_path()
        package_version = read_mod_version(source) if source.is_file() else None
        self._log_step(source.is_file() and package_version is not None, "Installer payload", f"ManCap v{package_version}" if package_version else "Payload missing or version unreadable")

        target = exe.parent / MOD_RELATIVE
        installed_version = read_mod_version(target)
        record = manifest_path(exe)
        if installed_version:
            self._log_step(True, "Installed ManCap version", f"v{installed_version} at {target}")
        elif target.exists():
            self._log_step(False, "Installed ManCap version", f"File exists but BUILD_ID could not be read: {target}")
        else:
            self._log_step(None, "Installed ManCap version", "Not installed for this runner yet.")

        if record.is_file():
            try:
                data = json.loads(record.read_text(encoding="utf-8"))
                expected_hash = data.get("installed_sha256")
                actual_hash = sha256(target) if target.is_file() else None
                hash_ok = bool(actual_hash and expected_hash and actual_hash == expected_hash)
                self._log_step(hash_ok, "Install record", "Installed script matches recorded SHA-256" if hash_ok else "Record or script hash does not match")
            except (OSError, ValueError, TypeError) as exc:
                self._log_step(False, "Install record", f"Could not verify: {exc}")
        else:
            self._log_step(None, "Install record", "No ManCap record for this runner.")

        ready = loader and config and scripts and source.is_file() and package_version is not None
        self.status.set("Setup check passed. Review the report for installed version and file integrity." if ready else "Setup check found missing requirements. See the ✕ items in the report.")
        return ready

    def _vise_help(self) -> None:
        messagebox.showinfo(
            "Install VISE for this runner",
            "For LMB 0.9.1 from Americas Launcher:\n"
            "1. Choose the exact larp.exe that Americas Launcher runs. It may be at the LMB install root rather than in bin.\n"
            "2. Install the official VISE Windows Runner Bundle into the folder containing that larp.exe.\n"
            "3. Launch that runner once, close the game, then click Check setup again.\n\n"
            "Official VISE releases: " + VISE_RELEASES_URL,
        )
        if messagebox.askyesno("Open VISE releases?", "Open the official VISE release page?"):
            webbrowser.open(VISE_RELEASES_URL)

    def _install(self) -> None:
        self._start_report("Install / update")
        exe = self._selected()
        if exe is None:
            self._log_step(False, "Runner", "No valid runner was selected.")
            return
        self.target.set(detect_target(exe))
        source = payload_path()
        target = exe.parent / MOD_RELATIVE
        record_path = manifest_path(exe)
        package_version = read_mod_version(source) if source.is_file() else None
        ok, detail = find_vise(exe.parent)
        self._log_step(True, "Runner", str(exe))
        self._log_step(ok, "VISE setup", detail)
        self._log_step(source.is_file() and package_version is not None, "Package", f"ManCap v{package_version}" if package_version else "Payload missing or version unreadable")
        if not ok:
            self.status.set("Install blocked: VISE is incomplete for this runner.")
            messagebox.showerror("VISE is needed", f"{detail}\n\nThe installer will not replace loader files.")
            return
        if not source.is_file() or package_version is None:
            self.status.set("Install blocked: the packaged ManCap script is missing or has no version.")
            messagebox.showerror("Package incomplete", f"ManCap payload is missing or unreadable:\n{source}\n\nDownload the complete package again.")
            return

        previous: dict = {}
        backup: Path | None = None
        is_update = record_path.is_file()
        if is_update:
            try:
                previous = json.loads(record_path.read_text(encoding="utf-8"))
                backup_text = previous.get("backup")
                backup = Path(backup_text) if backup_text else None
                recorded_target = Path(previous["installed_file"])
                if recorded_target.resolve() != target.resolve():
                    raise ValueError("The recorded install path does not match the selected runner.")
                installed_hash = previous.get("installed_sha256")
                if not target.is_file():
                    raise ValueError("The recorded ManCap script is missing.")
                if installed_hash and sha256(target) != installed_hash:
                    self._log_step(False, "Existing script integrity", "Installed file was edited after install; update stopped.")
                    self.status.set("Update blocked: the installed script changed after installation.")
                    messagebox.showerror("ManCap file changed", "The installed script was edited after installation. I will not overwrite it. Restore the installed copy or uninstall it first.")
                    return
                self._log_step(True, "Existing script integrity", f"v{read_mod_version(target) or 'unknown'} matches the install record.")
            except (OSError, ValueError, KeyError, TypeError) as exc:
                self._log_step(False, "Install record", str(exc))
                self.status.set("Update blocked: the install record could not be trusted.")
                messagebox.showerror("Install record damaged", f"Cannot safely update this installation:\n{exc}")
                return
        else:
            self._log_step(None, "Install type", "Fresh install for this runner.")

        current_version = read_mod_version(target)
        action = "UPDATE IN PLACE" if is_update else "FRESH INSTALL"
        preview = (
            f"Runtime: {detect_target(exe)}\nRunner: {exe}\n\n"
            f"Installed ManCap: {('v' + current_version) if current_version else 'not installed'}\n"
            f"New ManCap: v{package_version}\nAction: {action}\nFile: {target}\n\n"
            "Only scripts/mancap.luau is managed. Continue?"
        )
        if not messagebox.askyesno("Confirm ManCap install", preview):
            self._log_step(None, "Confirmation", "Canceled by user; no changes made.")
            self.status.set("No changes made.")
            return

        try:
            record_path.parent.mkdir(parents=True, exist_ok=True)
            target.parent.mkdir(parents=True, exist_ok=True)
            if target.exists() and backup is None:
                backup_dir = STATE_DIR / "backups" / record_path.stem
                backup_dir.mkdir(parents=True, exist_ok=True)
                backup = backup_dir / f"{MOD_NAME}.original"
                shutil.copy2(target, backup)
                self._log_step(True, "Backup", str(backup))
            elif backup is not None:
                self._log_step(True, "Backup", f"Existing original preserved at {backup}")
            else:
                self._log_step(None, "Backup", "No pre-existing script needed backup.")

            temp_path = target.with_name(target.name + ".mancap-tmp")
            shutil.copyfile(source, temp_path)
            self._log_step(True, "Stage payload", str(temp_path))
            os.replace(temp_path, target)
            self._log_step(True, "Replace script", str(target))

            installed_hash = sha256(target)
            expected_hash = sha256(source)
            hash_ok = installed_hash == expected_hash
            version_ok = read_mod_version(target) == package_version
            self._log_step(hash_ok, "SHA-256 verification", "Installed file matches package" if hash_ok else "Installed file differs from package")
            self._log_step(version_ok, "Version verification", f"Installed ManCap v{read_mod_version(target) or 'unknown'}; expected v{package_version}")
            if not hash_ok or not version_ok:
                raise OSError("Installed file did not match the packaged version.")

            record = {
                "schema": 1,
                "runtime": detect_target(exe),
                "runner": str(exe),
                "installed_file": str(target),
                "installed_sha256": installed_hash,
                "mod_version": package_version,
                "installer_version": APP_VERSION,
                "backup": str(backup) if backup else None,
                "installed_utc": datetime.now(timezone.utc).isoformat(),
            }
            manifest_temp = record_path.with_suffix(".tmp")
            manifest_temp.write_text(json.dumps(record, indent=2), encoding="utf-8")
            os.replace(manifest_temp, record_path)
            self._log_step(record_path.is_file(), "Install record", str(record_path))
            self._refresh_versions(exe)
            action_word = "Updated" if is_update else "Installed"
            self.status.set(f"{action_word} ManCap v{package_version}; verification passed.")
            self._log_step(True, "Result", f"{action_word} ManCap v{package_version} successfully.")
            messagebox.showinfo("ManCap install verified", f"{action_word} ManCap v{package_version} for {detect_target(exe)}.\n\nSHA-256 and installed version match the package.")
        except OSError as exc:
            for temp in (target.with_name(target.name + ".mancap-tmp"), record_path.with_suffix(".tmp")):
                try:
                    temp.unlink(missing_ok=True)
                except OSError:
                    pass
            self._log_step(False, "Result", f"Install/update incomplete: {exc}")
            self.status.set("Install/update failed. See the verbose report and log.")
            messagebox.showerror("Install/update incomplete", f"Could not finish installing ManCap:\n{exc}\n\nSee the verbose process report. Any backup remains in AppData.")

    def _uninstall(self) -> None:
        self._start_report("Uninstall")
        exe = self._selected()
        if exe is None:
            self._log_step(False, "Runner", "No valid runner was selected.")
            return
        self.target.set(detect_target(exe))
        self._refresh_versions(exe)
        record_path = manifest_path(exe)
        self._log_step(True, "Runner", str(exe))
        if not record_path.is_file():
            target = exe.parent / MOD_RELATIVE
            self._log_step(False, "Install record", "No ManCap install record exists for this runner.")
            self._log_step(target.is_file(), "Script file", "Present but untracked" if target.is_file() else "Not present")
            self.status.set("Uninstall not run: no install record for this runner.")
            messagebox.showinfo("ManCap not installed", "No ManCap install record exists for this runner. Check that the correct larp.exe is selected.")
            return
        try:
            record = json.loads(record_path.read_text(encoding="utf-8"))
            target = Path(record["installed_file"])
            if target.resolve() != (exe.parent / MOD_RELATIVE).resolve():
                raise ValueError("The recorded script path does not match the selected runner.")
            installed_hash = record.get("installed_sha256")
            backup_text = record.get("backup")
            backup = Path(backup_text) if backup_text else None
            self._log_step(True, "Install record", f"ManCap v{record.get('mod_version', read_mod_version(target) or 'unknown')}")
            self._log_step(target.is_file(), "Installed script", str(target))
        except (OSError, ValueError, KeyError, TypeError) as exc:
            self._log_step(False, "Install record", f"Cannot safely uninstall: {exc}")
            self.status.set("Uninstall blocked: install record is damaged.")
            messagebox.showerror("Install record damaged", f"Cannot safely uninstall:\n{exc}")
            return

        backup_root = (STATE_DIR / "backups" / record_path.stem).resolve()
        if backup is not None:
            try:
                if backup.resolve().parent != backup_root or backup.name != f"{MOD_NAME}.original":
                    raise ValueError("The backup path is outside ManCap's backup folder.")
                self._log_step(backup.is_file(), "Original backup", str(backup) if backup.is_file() else "Backup file is missing")
            except (OSError, ValueError) as exc:
                self._log_step(False, "Backup validation", str(exc))
                self.status.set("Uninstall blocked: backup path could not be trusted.")
                messagebox.showerror("Install record damaged", f"Cannot safely process backup:\n{exc}")
                return
        else:
            self._log_step(None, "Original backup", "No original script was present at install time.")

        edited = target.is_file() and bool(installed_hash) and sha256(target) != installed_hash
        recovery = STATE_DIR / "recovery" / record_path.stem / f"{MOD_NAME}.pre-uninstall"
        self._log_step(not edited, "Installed file integrity", "Unmodified since install" if not edited else f"Edited copy will be preserved at {recovery}")
        if not messagebox.askyesno(
            "Confirm ManCap uninstall",
            f"Remove ManCap from this runner?\n\nScript: {target}\n"
            + (f"The edited script will be preserved at:\n{recovery}\n\n" if edited else "")
            + "Any original file ManCap backed up at this path will be restored. VISE and other mods stay in place.",
        ):
            self._log_step(None, "Confirmation", "Canceled by user; no changes made.")
            self.status.set("No changes made.")
            return

        try:
            if edited:
                recovery.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(target, recovery)
                self._log_step(recovery.is_file(), "Preserve edited copy", str(recovery))
            if backup is not None and backup.is_file():
                expected_original_hash = sha256(backup)
                shutil.copy2(backup, target)
                restored = target.is_file() and sha256(target) == expected_original_hash
                self._log_step(restored, "Restore original script", str(target))
                if not restored:
                    raise OSError("Restored original script did not pass SHA-256 verification.")
            elif target.is_file():
                target.unlink()
                self._log_step(not target.exists(), "Remove ManCap script", str(target))
            else:
                self._log_step(True, "Remove ManCap script", "Already absent.")

            if backup is not None and backup.is_file():
                backup.unlink()
                self._log_step(not backup.exists(), "Remove backup copy", str(backup))
                try:
                    backup.parent.rmdir()
                except OSError:
                    pass
            record_path.unlink(missing_ok=True)
            record_removed = not record_path.exists()
            self._log_step(record_removed, "Remove install record", str(record_path))
            for folder in (record_path.parent, STATE_DIR / "backups", STATE_DIR):
                try:
                    folder.rmdir()
                except OSError:
                    pass
            removed = not target.exists() or (backup is not None and target.is_file())
            self._log_step(removed and record_removed, "Final verification", "ManCap removed; original script restored if one was backed up.")
            self._refresh_versions(exe)
            self.status.set("Uninstall completed; final verification passed.")
            self._log_step(True, "Result", "Uninstall completed.")
            messagebox.showinfo(
                "ManCap removed",
                "ManCap was removed and the install record was cleared. Any original script at this path was restored. VISE and other mods were left in place."
                + (f"\nAn edited copy was preserved at:\n{recovery}" if edited else ""),
            )
        except OSError as exc:
            self._log_step(False, "Result", f"Uninstall incomplete: {exc}")
            self.status.set("Uninstall incomplete. See the report; remaining files were left for recovery.")
            messagebox.showerror("Uninstall incomplete", f"Could not finish uninstalling:\n{exc}\n\nSee the verbose process report. Any remaining file was left for recovery.")

    def _open_scripts(self) -> None:
        raw = self.runner.get().strip().strip('"')
        if not raw or not Path(raw).is_file():
            self._log_step(False, "Open scripts folder", "Choose a valid runner first.")
            return
        folder = Path(raw).resolve().parent / "scripts"
        if not folder.is_dir():
            self._log_step(False, "Open scripts folder", f"Folder not found: {folder}")
            messagebox.showwarning("Scripts folder missing", "Run Check setup first; the selected runner may not have VISE installed.")
            return
        os.startfile(folder)
        self._log_step(True, "Open scripts folder", str(folder))

    def _copy_report(self) -> None:
        report = "\n".join(self.report_lines)
        if not report:
            report = "No process report yet. Click Check setup first."
        self.clipboard_clear()
        self.clipboard_append(report)
        self._log_step(True, "Copy report", "Verbose report copied to clipboard.")
        self.status.set("Report copied. Paste it wherever you need it.")

    def _open_report(self) -> None:
        try:
            STATE_DIR.mkdir(parents=True, exist_ok=True)
            if not self.log_path.exists():
                self.log_path.write_text("ManCap installer report log\n", encoding="utf-8")
            os.startfile(self.log_path)
            self._log_step(True, "Open report log", str(self.log_path))
        except OSError as exc:
            self._log_step(False, "Open report log", str(exc))
            messagebox.showerror("Could not open report log", str(exc))


if __name__ == "__main__":
    Installer().mainloop()
