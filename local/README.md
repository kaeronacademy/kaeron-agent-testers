# Running the testers on this PC

No GitHub, no token. Android only: iOS simulators need a Mac.

```powershell
cd D:\KAERON\kaeron-agent-testers
powershell -ExecutionPolicy Bypass -File local\run-local.ps1                     # ravi + malik, KAERON mobile APK, Sonnet
powershell -ExecutionPolicy Bypass -File local\run-local.ps1 -Personas ravi,grace,layla -Model haiku
powershell -ExecutionPolicy Bypass -File local\run-local.ps1 -Apk C:\path\app.apk -Headless -Dashboard
```

- **App:** `-Apk` defaults to `D:\KAERON\kaeron-mobile\build\app\outputs\flutter-apk\app-release.apk`.
  Rebuild it first (`flutter build apk --release` in kaeron-mobile). Without Supabase dart-defines
  it is the offline demo, so no real accounts or children's data are touched.
- **Personas:** the Android ids in `personas.json` (anna, malik, layla, kenji, grace, lucia, ravi,
  olga, felipe, mehmet). Each runs on its own fresh emulator, one after another.
- **Cost:** each agent uses your Claude login (subscription usage). Haiku is cheapest; Sonnet finds more.
- **Results:** `runs\local-<time>\SUMMARY.md`, one `<persona>.log` each, screenshots and reports under
  `runs\local-<time>\<persona>\results\`. `runs\` is git-ignored and nothing leaves this PC.
  See the screens as a map: `python scripts\dashboard.py runs\local-<time>`.

## What run-local.ps1 does

1. Makes a dedicated AVD per device profile (`kaeron-tester-<profile>`, Android 15 image), never
   touching your own emulators, and boots it wiped, on port 5580 only (`ANDROID_SERIAL`).
2. Runs the template's unchanged `scripts/android/run_agent.sh` in Git Bash with the persona's
   settings (font size, theme, language, location, contrast, colour filter, network).
3. Moves `results/` into the run folder, shuts the emulator down, then writes `SUMMARY.md`.

`bin/claude` starts each tester agent cut off from your own setup: no user settings, plugins,
hooks or MCP servers, no tokens/keys from your environment, no saved session. Probed 2026-12-10:
network, writes, deletes, reads outside the repo and `env` are denied; only the tools
run_agent.sh grants work. `bin/python3` points the scripts' `python3` at your real Python.

## Differences from the GitHub version

- Android only; every persona uses the Android 15 image (its device profile still applies).
- Analytics/ad hosts are not blocked (KAERON mobile has no analytics SDK).
- Results are not encrypted: they never leave this PC.
- Taps logged for replay miss the typed text (`type.py` calls adb.exe directly on Windows), so the
  experimental replay features are not supported locally.
