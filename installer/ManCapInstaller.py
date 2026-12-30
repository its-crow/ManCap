"""ManCap one-click Windows installer for GTA VI VISE scripts."""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import sys
import webbrowser
from datetime import datetime, timezone
from pathlib import Path
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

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
    return True, "VISE Luau loader found."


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
        self.title("ManCap — Install or Uninstall")
        self.geometry("720x430")
        self.minsize(660, 400)
        self.runner = tk.StringVar()
        self.target = tk.StringVar(value="Select the larp.exe used to launch GTA VI.")
        self.status = tk.StringVar(value="Choose your runner executable to check VISE.")
        self._build_ui()

    def _build_ui(self) -> None:
        root = ttk.Frame(self, padding=20)
        root.pack(fill="both", expand=True)
        ttk.Label(root, text="ManCap", font=("Segoe UI", 24, "bold")).pack(anchor="w")
        ttk.Label(root, text="NPC restraint and escort prototype for GTA VI", font=("Segoe UI", 10)).pack(anchor="w", pady=(0, 14))

        area = ttk.Frame(root, padding=14)
        area.pack(fill="x")
        ttk.Label(area, text="Select the exact runner .exe you use to launch the game").grid(row=0, column=0, columnspan=2, sticky="w")
        ttk.Entry(area, textvariable=self.runner).grid(row=1, column=0, sticky="ew", pady=(6, 8))
        ttk.Button(area, text="Choose runner .exe…", command=self._choose_runner).grid(row=1, column=1, padx=(8, 0))
        ttk.Label(area, text="Runtime").grid(row=2, column=0, sticky="w", pady=(4, 2))
        ttk.Entry(area, textvariable=self.target, state="readonly").grid(row=3, column=0, columnspan=2, sticky="ew")
        ttk.Label(area, textvariable=self.status, wraplength=620).grid(row=4, column=0, columnspan=2, sticky="w", pady=(12, 6))
        area.columnconfigure(0, weight=1)

        buttons = ttk.Frame(root)
        buttons.pack(anchor="w", pady=(8, 12))
        ttk.Button(buttons, text="Check setup", command=self._check).pack(side="left")
        ttk.Button(buttons, text="How to install VISE", command=self._vise_help).pack(side="left", padx=8)
        ttk.Button(buttons, text="Install / Update ManCap", command=self._install).pack(side="left", padx=8)
        ttk.Button(buttons, text="Uninstall ManCap", command=self._uninstall).pack(side="left")

        ttk.Label(
            root,
            text="ManCap only installs scripts/mancap.luau beside the selected runner. It does not replace VISE, touch game saves, or change other mod files.",
            wraplength=660,
        ).pack(anchor="w", pady=(4, 0))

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
        exe = self._selected()
        if exe is None:
            return False
        ok, detail = find_vise(exe.parent)
        self.target.set(detect_target(exe))
        files = (exe.parent / "BUILD.txt", exe.parent / "version.json", exe.parent / "installed-version.txt", exe.parent.parent / "BUILD.txt")
        build_text = next((p.read_text(encoding="utf-8", errors="ignore") for p in files if p.is_file()), "")
        build_note = f"Game build {SUPPORTED_BUILD} identified." if SUPPORTED_BUILD in build_text else f"Game build not confirmed; expected {SUPPORTED_BUILD}."
        if ok:
            self.status.set(f"Runner: {exe}\n{detail} {build_note}\nInstall target: {exe.parent / MOD_RELATIVE}")
            return True
        self.status.set(f"Runner: {exe}\n{detail} {build_note}")
        messagebox.showwarning("VISE is needed", f"{detail}\n\nInstall VISE for this exact runner, then check setup again. ManCap will not replace loader files.")
        return False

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
        exe = self._selected()
        if exe is None:
            return
        ok, detail = find_vise(exe.parent)
        if not ok:
            self._check()
            return
        source = payload_path()
        if not source.is_file():
            messagebox.showerror("Package incomplete", f"ManCap payload is missing:\n{source}\n\nDownload the complete package again.")
            return

        target = exe.parent / MOD_RELATIVE
        record_path = manifest_path(exe)
        previous = {}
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
                if target.is_file() and installed_hash and sha256(target) != installed_hash:
                    messagebox.showerror("ManCap file changed", "The installed script was edited after installation. I will not overwrite it. Restore the installed copy or uninstall it first.")
                    return
            except (OSError, ValueError, KeyError, TypeError) as exc:
                messagebox.showerror("Install record damaged", f"Cannot safely update this installation:\n{exc}")
                return

        action = "UPDATE IN PLACE" if is_update else "FRESH INSTALL"
        preview = (
            f"Runtime: {detect_target(exe)}\nRunner: {exe}\n\nAction: {action}\n"
            f"File: {target}\n\nOnly this file will be installed. Existing file backup, if needed, stays in AppData. Continue?"
        )
        if not messagebox.askyesno("Confirm ManCap install", preview):
            return

        record_path.parent.mkdir(parents=True, exist_ok=True)
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists() and backup is None:
            backup_dir = STATE_DIR / "backups" / record_path.stem
            backup_dir.mkdir(parents=True, exist_ok=True)
            backup = backup_dir / f"{MOD_NAME}.original"
            shutil.copy2(target, backup)

        temp_path = target.with_name(target.name + ".mancap-tmp")
        try:
            shutil.copyfile(source, temp_path)
            os.replace(temp_path, target)
            record = {
                "schema": 1,
                "runtime": detect_target(exe),
                "runner": str(exe),
                "installed_file": str(target),
                "installed_sha256": sha256(target),
                "backup": str(backup) if backup else None,
                "installed_utc": datetime.now(timezone.utc).isoformat(),
            }
            record_path.write_text(json.dumps(record, indent=2), encoding="utf-8")
        except OSError as exc:
            temp_path.unlink(missing_ok=True)
            messagebox.showerror("Install failed", f"ManCap could not finish installing:\n{exc}\n\nAny backup remains in AppData.")
            return

        messagebox.showinfo(
            "ManCap installed",
            f"{'Updated' if is_update else 'Installed'} for {detect_target(exe)}.\n\n"
            "Launch the same runner. Aim at an NPC and press J, U to escort, and K to release.",
        )

    def _uninstall(self) -> None:
        exe = self._selected()
        if exe is None:
            return
        record_path = manifest_path(exe)
        if not record_path.is_file():
            messagebox.showinfo("ManCap not installed", "No ManCap install record exists for this runner.")
            return
        try:
            record = json.loads(record_path.read_text(encoding="utf-8"))
            target = Path(record["installed_file"])
            if target.resolve() != (exe.parent / MOD_RELATIVE).resolve():
                raise ValueError("The recorded script path does not match the selected runner.")
            installed_hash = record.get("installed_sha256")
            backup_text = record.get("backup")
            backup = Path(backup_text) if backup_text else None
        except (OSError, ValueError, KeyError, TypeError) as exc:
            messagebox.showerror("Install record damaged", f"Cannot safely uninstall:\n{exc}")
            return

        backup_root = (STATE_DIR / "backups" / record_path.stem).resolve()
        if backup is not None:
            try:
                if backup.resolve().parent != backup_root or backup.name != f"{MOD_NAME}.original":
                    raise ValueError("The backup path is outside ManCap's backup folder.")
            except (OSError, ValueError) as exc:
                messagebox.showerror("Install record damaged", f"Cannot safely process backup:\n{exc}")
                return

        edited = target.is_file() and installed_hash and sha256(target) != installed_hash
        recovery = STATE_DIR / "recovery" / record_path.stem / f"{MOD_NAME}.pre-uninstall"
        if not messagebox.askyesno(
            "Confirm ManCap uninstall",
            f"Remove ManCap from this runner?\n\nScript: {target}\n"
            + (f"The edited script will be preserved at:\n{recovery}\n\n" if edited else "")
            + "Any file ManCap backed up at this path will be restored. VISE and other mods stay in place.",
        ):
            return

        try:
            if edited:
                recovery.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(target, recovery)
            if backup is not None and backup.is_file():
                shutil.copy2(backup, target)
            elif target.is_file():
                target.unlink()
            if backup is not None:
                backup.unlink(missing_ok=True)
                try:
                    backup.parent.rmdir()
                except OSError:
                    pass
            record_path.unlink(missing_ok=True)
            for folder in (record_path.parent, STATE_DIR / "backups", STATE_DIR):
                try:
                    folder.rmdir()
                except OSError:
                    pass
        except OSError as exc:
            messagebox.showerror("Uninstall incomplete", f"Could not finish uninstalling:\n{exc}\n\nAny remaining file was left for recovery.")
            return

        messagebox.showinfo(
            "ManCap removed",
            "ManCap was removed. Any original script at this path was restored. VISE and other mods were left in place."
            + (f"\nAn edited copy was preserved at:\n{recovery}" if edited else ""),
        )


if __name__ == "__main__":
    Installer().mainloop()
