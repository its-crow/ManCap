# Building the ManCap v0.6.0 installer / updater

This repository contains the VISE Luau mod source and the Python installer / updater source. Installer v0.6.0 embeds the ManCap v0.5.0 script payload into a standalone Windows executable.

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
pyinstaller --noconfirm --clean --onefile --windowed --name ManCap-v0.6.0 --add-data "payload/mancap.luau;payload" installer/ManCapInstaller.py
```

The executable will be at:

```text
dist\ManCap-v0.6.0.exe
```

## Source files

- `mod/scripts/mancap.luau` — readable VISE mod source (v0.5.0)
- `payload/mancap.luau` — script bundled into the installer; keep this synchronized with the mod source
- `installer/ManCapInstaller.py` — installer / updater / uninstaller source (v0.6.0)
- `.github/workflows/build-installer.yml` — release packaging workflow

The GitHub release includes the versioned installer and a plain-text quick guide. GitHub also provides source archives for the release tag.
