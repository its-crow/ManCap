# Building ManCap v0.3.1

This repository contains the Luau script source and the Python installer source. The installer bundles `payload/mancap.luau` into a standalone Windows executable.

## Requirements

- Windows 10 or 11
- Python 3.12
- Internet access to install PyInstaller

## Build the executable

Open PowerShell in the repository root and run:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install --upgrade pip pyinstaller
pyinstaller --noconfirm --clean --onefile --windowed --name ManCap-v0.3.1 --add-data "payload/mancap.luau;payload" installer/ManCapInstaller.py
```

The executable will be at:

```text
dist\ManCap-v0.3.1.exe
```

## Source files

- `mod/scripts/mancap.luau` — readable VISE script source
- `payload/mancap.luau` — script bundled into the installer; keep this in sync with the mod source
- `installer/ManCapInstaller.py` — Windows installer and uninstaller
- `.github/workflows/build-installer.yml` — release packaging workflow

The published GitHub release includes the versioned installer and a plain-text installation README. GitHub also provides source archives for the release tag.
