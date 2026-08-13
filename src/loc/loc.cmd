@echo off
rem ============================================================
rem  loc.cmd - stats of committed code lines by time/author
rem  core logic is in loc.ps1 (same dir), this file only passes args
rem
rem  usage:
rem    loc                      today, only current git user
rem    loc -A all -D 2026-07   all authors in 2026-07
rem    loc -A zhong             fuzzy match author
rem    loc -D 2026 -By month    monthly breakdown of 2026
rem
rem  options:
rem    -A author   all=everyone; other=fuzzy match; default=current git user
rem    -D time     yyyy-MM-dd / yyyy-MM / yyyy; default=today
rem    -By level   day|month|year; auto by -D
rem    -G          all branches (git log --all); default=current branch only
rem ============================================================
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0loc.ps1" %*
