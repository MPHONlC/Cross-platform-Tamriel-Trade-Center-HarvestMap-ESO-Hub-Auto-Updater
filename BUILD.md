# Building the scripts

The files in `dist/` are ready to run as they are. You only need this if you want to rebuild them from the source in `src/`, or to check that the copy you downloaded matches the source.

These are interpreted scripts, not compiled programs, so "building" just assembles the many files under `src/` into one file per platform. The output is plain text you can read.

## What you need

- **bash** and **perl** to build. Both ship with Linux and macOS; on Windows use WSL or Git Bash.
- **PowerShell 7+** (`pwsh`) as well if you want to run the test suite, which exercises the Windows build.

## Build

From the project root:

    make build

That writes three files to `dist/`:

    dist/Linux_Tamriel_Trade_Center.sh
    dist/macOS_Tamriel_Trade_Center.sh
    dist/Windows_Tamriel_Trade_Center.bat

`make build` just calls `scripts/build.sh`, so `bash scripts/build.sh` on its own does the same thing.

## Check your copy against the source

    make check

This rebuilds in memory and fails if `dist/` is out of date or the version stamp does not match `VERSION`. Run it to confirm a downloaded `dist/` file was built from the source beside it and nothing was changed in between.

## Run the tests

    make test

Checks that the three builds behave identically where they should, across Linux, macOS and Windows logic. It needs `pwsh` on the path for the Windows cases.

## Stamp a version

    make version                      # new CalVer from the current UTC+8 time
    make version V=2026.09.30.12.00   # a specific stamp

The version follows `YYYY.MM.DD.HH.mm`.

## What the build actually does

`scripts/build.sh` takes each platform's `main.sh` (or `launcher.bat` plus `main.ps1` for Windows) and inlines every `source "$LTTC_SRC/..."` line with the file it names, so the whole program becomes one file. Lines tagged `#src-only` are development helpers and are left out of the build. The Windows file is written with CRLF line endings. Each Linux and macOS build is syntax-checked with `bash -n` before it is accepted.

Because the build only concatenates text, you can diff a freshly built `dist/` file against the one you downloaded and confirm they are the same.
