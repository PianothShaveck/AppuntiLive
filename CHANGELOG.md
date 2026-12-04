# Changelog

All notable changes to **AppuntiLive** are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-04

### Added
- **Standalone On-Device Speech Recognition (Apple Silicon CoreML):**
  - **Nvidia Parakeet TDT v3** (via FluidAudio) — ultra-fast local transcription across 25 European languages on the Apple Neural Engine.
  - **Whisper Large v3 Turbo** (via WhisperKit) — optional 99-language local engine supporting Chinese, Japanese, Korean, Arabic, and more.
  - Custom local model folder selection to reuse existing WhisperKit, FluidAudio, or MacWhisper model caches without duplicating disk space.
  - Optional MacWhisper CLI mode with installed model selector and dynamic language filtering (never launched automatically).
- **Persistent Acoustic Speaker Diarization (Voiceprints):**
  - On-device CoreML speaker diarization + 256-dim WeSpeaker voiceprint centroids that recognize returning speakers accurately across long turns and persist across restarts.
  - Live **Speakers** popover (`👥`) to rename or pre-define speakers during recording, with instant local note updates and AI speaker mapping sync.
- **Flexible Live AI Summarization (Incremental Patches):**
  - Supports **Google Gemini API** (`gemini-3.5-flash-lite`), **Codex CLI / ChatGPT account** (`gpt-6-luna` / `gpt-6.2-sol`), and **OpenAI / Compatible APIs** (`gpt-6-luna`, custom Base URL), with API keys stored securely in macOS Keychain.
  - Works smoothly in **Transcription-only mode** if no summary provider is configured yet.
- **Privacy-First Opt-In Audio Saving:**
  - **Zero audio is saved to disk by default** (live capture runs purely in memory).
  - Optional **Save audio** toggle allows explicit opt-in `.m4a` recording when desired.
- **Crash-Safe Auto-Save & Session Recovery:**
  - Atomic auto-save of transcript, notes, speaker names, and voiceprints with automatic recovery on relaunch and a 30-session history archive.
- **Audio & Video File Import:**
  - Import `.m4a`, `.mp3`, `.wav`, `.mp4`, `.mov`, and more via `⌘O` or drag & drop, with batched incremental summarization.
- **7-Language Interface & Built-In Installer / Updater:**
  - Instant UI switching across **Italiano, English, Español, Français, Deutsch, 中文 (简体), 日本語**.
  - Built-in **Models & Dependencies** installer and automatic **GitHub Releases** update checker with release notes and one-click update & restart.
